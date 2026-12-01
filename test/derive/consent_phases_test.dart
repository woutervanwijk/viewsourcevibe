import 'package:flutter_test/flutter_test.dart';
import 'package:view_source_vibe/models/inspection/consent_run.dart';
import 'package:view_source_vibe/models/inspection/observed.dart';
import 'package:view_source_vibe/models/inspection/page_inspection.dart';
import 'package:view_source_vibe/services/derive/consent_phases.dart';
import 'package:view_source_vibe/services/detection/engine.dart';
import 'package:view_source_vibe/models/settings.dart';

import 'fixtures.dart';

ConsentStep _step(ConsentAction a, {bool confirmed = true}) => ConsentStep(
    action: a,
    method: ConsentMethod.button,
    confirmed: confirmed,
    at: DateTime(2026));

PageInspection _withRun(ConsentRun run) =>
    inspection(browser: browserSnap(dom: '<html></html>'))
        .copyWith(consent: Present(run, source: DataSource.browser));

ConsentPhaseData _data(
        {List<String> requests = const [], List<String> cookies = const []}) =>
    ConsentPhaseData(requests: requests, cookies: cookies);

const _ga = 'https://www.google-analytics.com/g/collect?v=2&tid=G-1';
const _fb = 'https://connect.facebook.net/en_US/sdk.js';
const _gtm = 'https://www.googletagmanager.com/gtm.js?id=GTM-ABCD12';

ConsentPhasesView _reject({required bool confirmed}) =>
    deriveConsentPhases(_withRun(ConsentRun(
      mode: ConsentMode.rejectAll,
      steps: [_step(ConsentAction.reject, confirmed: confirmed)],
      outcome: ConsentOutcome.handled,
      phases: {
        ConsentPhase.before: _data(requests: [_ga]),
        ConsentPhase.afterReject: _data(requests: [_ga, _fb]),
      },
    )))!;

Map<String, ConsentGroup> _byId(List<ConsentGroup> groups) =>
    {for (final g in groups) g.id: g};

void main() {
  test('returns null without a consent run', () {
    expect(deriveConsentPhases(inspection(browser: browserSnap())), isNull);
  });

  test(
      'before has no trackers, after accept has Facebook, X, Instagram and Google Ads',
      () {
    final view = deriveConsentPhases(_withRun(ConsentRun(
      mode: ConsentMode.acceptAll,
      steps: [_step(ConsentAction.accept)],
      outcome: ConsentOutcome.handled,
      phases: {
        ConsentPhase.before: _data(requests: [
          'https://tarteaucitron.io/load.js?domain=info.gouv.fr',
          'https://zhsv.info.gouv.fr/ea.js',
        ]),
        ConsentPhase.afterAccept: _data(requests: [
          'https://connect.facebook.net/en_US/sdk.js',
          'https://platform.twitter.com/widgets.js',
          'https://www.instagram.com/embed.js',
          'https://adservice.google.com/ddm/fls/z/src=14722832;type=x;cat=y',
        ], cookies: [
          '_gcl_au'
        ]),
      },
    )))!;
    final before = view.namesActiveIn(ConsentPhase.before);
    for (final n in ['Facebook', 'X (Twitter)', 'Instagram', 'Google Ads']) {
      expect(before, isNot(contains(n)));
    }
    final after = view.namesActiveIn(ConsentPhase.afterAccept);
    expect(after, containsAll(['Facebook', 'Instagram', 'Google Ads']));
    expect(after, contains('X (Twitter)'));
    expect(view.inPhase(ConsentPhase.afterAccept).map((t) => t.name),
        containsAll(['Facebook', 'Instagram', 'Google Ads']));
  });

  test(
      'a tracker active before and after a confirmed reject is listed in despiteReject',
      () {
    final view = deriveConsentPhases(_withRun(ConsentRun(
      mode: ConsentMode.rejectAll,
      steps: [_step(ConsentAction.reject)],
      outcome: ConsentOutcome.handled,
      phases: {
        ConsentPhase.before: _data(requests: [_ga]),
        ConsentPhase.afterReject: _data(requests: [_ga]),
      },
    )))!;
    expect(view.despiteReject, ['Google Analytics']);
    final t = view.trackers.single;
    expect(t.firstPhase, ConsentPhase.before);
    expect(t.continuedAfterReject, isTrue);
  });

  test('a tracking cookie surviving a confirmed reject counts', () {
    final view = deriveConsentPhases(_withRun(ConsentRun(
      mode: ConsentMode.rejectAll,
      steps: [_step(ConsentAction.reject)],
      outcome: ConsentOutcome.handled,
      phases: {
        ConsentPhase.before: _data(cookies: ['_ga']),
        ConsentPhase.afterReject: _data(cookies: ['_ga']),
      },
    )))!;
    expect(view.despiteReject, ['Google Analytics']);
  });

  test('despiteReject is empty when the reject was not confirmed', () {
    final view = deriveConsentPhases(_withRun(ConsentRun(
      mode: ConsentMode.rejectAll,
      steps: [_step(ConsentAction.reject, confirmed: false)],
      outcome: ConsentOutcome.partial,
      phases: {
        ConsentPhase.before: _data(requests: [_ga]),
        ConsentPhase.afterReject: _data(requests: [_ga]),
      },
    )))!;
    expect(view.namesActiveIn(ConsentPhase.afterReject), ['Google Analytics']);
    expect(view.despiteReject, isEmpty);
  });

  test(
      'a Leave alone run still yields a view; the card shows when already answered',
      () {
    final view = deriveConsentPhases(_withRun(ConsentRun(
      mode: ConsentMode.leaveAlone,
      alreadyAnswered: true,
      outcome: ConsentOutcome.notNeeded,
      phases: {
        ConsentPhase.before: _data(requests: [_ga])
      },
    )))!;
    expect(view.hasSteps, isFalse);
    expect(view.showsCard, isTrue);
    expect(view.namesActiveIn(ConsentPhase.before), ['Google Analytics']);

    final plain = deriveConsentPhases(_withRun(const ConsentRun(
        mode: ConsentMode.leaveAlone, outcome: ConsentOutcome.notNeeded)))!;
    expect(plain.showsCard, isFalse);
  });

  group('groups', () {
    test('the kept-running tag needs a confirmed reject', () {
      final unconfirmed = _byId(_reject(confirmed: false).groups(const []));
      expect(unconfirmed['before']!.entries.single.tag, isNull);
      final confirmed = _byId(_reject(confirmed: true).groups(const []));
      expect(confirmed['before']!.entries.single.tag,
          'kept running after you refused');
    });

    test('trackers first seen after an unconfirmed reject get their own group',
        () {
      final groups = _byId(_reject(confirmed: false).groups(const []));
      expect(groups.keys, isNot(contains('despiteReject')));
      final g = groups['afterRejectUnconfirmed']!;
      expect(g.title, 'After your refusal (not confirmed)');
      expect(g.names, ['Facebook']);
      expect(g.alarm, isFalse);
    });

    test('a confirmed reject shows the red group and no unconfirmed one', () {
      final groups = _byId(_reject(confirmed: true).groups(const []));
      expect(groups.keys, isNot(contains('afterRejectUnconfirmed')));
      expect(groups['despiteReject']!.title, 'Loaded although you refused');
      expect(groups['despiteReject']!.alarm, isTrue);
      expect(groups['despiteReject']!.names, ['Google Analytics', 'Facebook']);
    });

    test('trackers the phases did not record are listed last', () {
      final page =
          detect(pageUrl: 'https://example.com/', requests: [_ga, _fb, _gtm]);
      final groups = _reject(confirmed: true).groups(page);
      expect(groups.last.id, 'other');
      expect(groups.last.title, 'Other trackers on this page');
      expect(groups.last.names, ['Google Tag Manager']);
    });

    test('no groups without a consent action', () {
      final view = deriveConsentPhases(_withRun(ConsentRun(
        mode: ConsentMode.leaveAlone,
        outcome: ConsentOutcome.notNeeded,
        phases: {
          ConsentPhase.before: _data(requests: [_ga])
        },
      )))!;
      expect(view.groups(detect(requests: [_ga])), isEmpty);
    });
  });
}
