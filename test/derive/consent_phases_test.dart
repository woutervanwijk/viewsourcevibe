import 'package:flutter_test/flutter_test.dart';
import 'package:view_source_vibe/models/inspection/consent_run.dart';
import 'package:view_source_vibe/models/inspection/observed.dart';
import 'package:view_source_vibe/models/inspection/page_inspection.dart';
import 'package:view_source_vibe/services/derive/consent_phases.dart';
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
}
