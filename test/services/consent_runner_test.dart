import 'package:flutter_test/flutter_test.dart';
import 'package:view_source_vibe/models/inspection/consent_run.dart';
import 'package:view_source_vibe/models/settings.dart';
import 'package:view_source_vibe/services/consent_runner.dart';

class FakeConsentPage implements ConsentPage {
  /// Result per op; a missing op returns null.
  final Map<String, Map<String, dynamic>?> results;
  final List<List<String>> urlLists;
  final List<String> cookies;
  final Object? urlsError;
  final int? throwOnUrlCall;
  final void Function(String op)? onConsent;
  final ops = <String>[];
  var _urlCall = 0;
  @override
  Uri? currentUrl;

  FakeConsentPage({
    required this.results,
    this.urlLists = const [[]],
    this.cookies = const [],
    this.urlsError,
    this.throwOnUrlCall,
    this.onConsent,
    this.currentUrl,
  });

  @override
  Future<Map<String, dynamic>?> consent(String op) async {
    ops.add(op);
    onConsent?.call(op);
    return results[op];
  }

  @override
  Future<List<String>> resourceUrls() async {
    if (urlsError != null) throw urlsError!;
    if (_urlCall == throwOnUrlCall) throw StateError('late boom');
    final i = _urlCall < urlLists.length ? _urlCall : urlLists.length - 1;
    _urlCall++;
    return urlLists[i];
  }

  @override
  Future<List<String>> cookieNames() async => cookies;

  @override
  Future<void> waitQuiet(Duration cap) async {}
}

Map<String, dynamic> _r(
        {String? tool = 'cmp',
        String? method = 'api',
        bool present = true,
        bool answered = false,
        bool ok = true}) =>
    {
      'tool': tool,
      'method': method,
      'present': present,
      'answered': answered,
      'ok': ok
    };

void main() {
  final pageUrl = Uri.parse('https://example.com/page');
  final now = DateTime.utc(2026, 12, 1);
  ConsentRunner runner(ConsentPage p) => ConsentRunner(p, clock: () => now);

  test('leave alone only probes', () async {
    final page = FakeConsentPage(results: {'probe': _r()});
    final run = await runner(page).run(ConsentMode.leaveAlone, pageUrl);
    expect(page.ops, ['probe']);
    expect(run.outcome, ConsentOutcome.notNeeded);
    expect(run.phases.keys, [ConsentPhase.before]);
  });

  test('leave alone reports already answered', () async {
    final page = FakeConsentPage(results: {
      'probe': _r(tool: 'tarteaucitron', answered: true),
    });
    final run = await runner(page).run(ConsentMode.leaveAlone, pageUrl);
    expect(run.alreadyAnswered, isTrue);
    expect(run.tool, 'tarteaucitron');
  });

  test('compare via api records three phases', () async {
    final page = FakeConsentPage(
      results: {
        'probe': _r(),
        'reject': _r(),
        'accept': _r(),
        'check': _r(answered: true),
      },
      urlLists: [
        ['a'],
        ['a', 'b'],
        ['a', 'b', 'fb'],
      ],
      cookies: ['c1'],
    );
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.phases[ConsentPhase.before]!.requests, ['a']);
    expect(run.phases[ConsentPhase.afterReject]!.requests, ['b']);
    expect(run.phases[ConsentPhase.afterAccept]!.requests, ['fb']);
    expect(run.phases[ConsentPhase.afterAccept]!.cookies, ['c1']);
    expect(run.steps.length, 2);
    expect(run.steps.every((s) => s.confirmed), isTrue);
    expect(run.steps.first.at, now);
    expect(run.outcome, ConsentOutcome.handled);
  });

  test('compare with button only rejects and marks accept impossible',
      () async {
    final page = FakeConsentPage(results: {
      'probe': _r(present: false, method: null),
      'reject': _r(method: 'button', present: false),
      'check': _r(answered: true),
    });
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.outcome, ConsentOutcome.partial);
    expect(run.note, 'accept not possible (no API)');
    expect(page.ops.contains('accept'), isFalse);
    expect(run.steps.single.method, ConsentMethod.button);
  });

  test('same-URL reload keeps phases', () async {
    final page = FakeConsentPage(
      results: {
        'probe': _r(),
        'reject': _r(),
        'accept': _r(),
        'check': _r(answered: true),
      },
      urlLists: [
        ['a'],
        ['a', 'b'],
        ['x', 'fb'],
      ],
    );
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.phases[ConsentPhase.afterAccept]!.requests, ['x', 'fb']);
    expect(run.outcome, ConsentOutcome.handled);
  });

  test('navigation away ends the run as partial', () async {
    late FakeConsentPage page;
    page = FakeConsentPage(
      results: {'probe': _r(), 'reject': _r(), 'accept': _r(), 'check': _r()},
      currentUrl: pageUrl,
      onConsent: (op) {
        if (op == 'reject') {
          page.currentUrl = Uri.parse('https://example.com/o');
        }
      },
    );
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.outcome, ConsentOutcome.partial);
    expect(run.note, 'site navigated away');
    expect(page.ops.contains('accept'), isFalse);
    expect(run.phases.containsKey(ConsentPhase.before), isTrue);
  });

  test('fragment-only URL change is not navigation', () async {
    final page = FakeConsentPage(
      results: {'probe': _r(), 'reject': _r(), 'check': _r(answered: true)},
      currentUrl: Uri.parse('https://example.com/page#top'),
    );
    final run = await runner(page).run(ConsentMode.rejectAll, pageUrl);
    expect(run.outcome, ConsentOutcome.handled);
  });

  test('no banner is not handled', () async {
    final page = FakeConsentPage(results: {
      'probe': _r(present: false, method: null),
      'reject': _r(present: false, method: null, ok: false),
    });
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.outcome, ConsentOutcome.notHandled);
    expect(page.ops.contains('accept'), isFalse);
  });

  test('page errors become notHandled', () async {
    final page = FakeConsentPage(
        results: {'probe': _r()}, urlsError: StateError('boom'));
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.outcome, ConsentOutcome.notHandled);
    expect(run.note, contains('boom'));
  });

  test('null probe map is nothing found, not an exception', () async {
    final page = FakeConsentPage(results: {});
    final run = await runner(page).run(ConsentMode.rejectAll, pageUrl);
    expect(run.outcome, ConsentOutcome.notHandled);
    expect(run.note, isNull);
  });

  test('unconfirmed reject is recorded', () async {
    final page = FakeConsentPage(results: {
      'probe': _r(),
      'reject': _r(),
      'check': _r(answered: false),
    });
    final run = await runner(page).run(ConsentMode.rejectAll, pageUrl);
    expect(run.steps.single.confirmed, isFalse);
    expect(run.rejectConfirmed, isFalse);
    expect(run.outcome, ConsentOutcome.handled);
  });

  test('reload in reject phase is not carried into accept phase', () async {
    final page = FakeConsentPage(
      results: {
        'probe': _r(),
        'reject': _r(),
        'accept': _r(),
        'check': _r(answered: true),
      },
      urlLists: [
        ['a'],
        ['x', 'y'],
        ['x', 'y', 'fb'],
      ],
    );
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.phases[ConsentPhase.afterReject]!.requests, ['x', 'y']);
    expect(run.phases[ConsentPhase.afterAccept]!.requests, ['fb']);
  });

  test('redirect at load is not navigation away', () async {
    final page = FakeConsentPage(
      results: {
        'probe': _r(),
        'reject': _r(),
        'accept': _r(),
        'check': _r(answered: true),
      },
      currentUrl: Uri.parse('https://www.example.com/'),
    );
    final run = await runner(page)
        .run(ConsentMode.compare, Uri.parse('http://example.com/'));
    expect(run.outcome, ConsentOutcome.handled);
    expect(run.note, isNull);
  });

  test('error in a later phase keeps earlier phases', () async {
    final page = FakeConsentPage(
      results: {
        'probe': _r(),
        'reject': _r(),
        'accept': _r(),
        'check': _r(answered: true),
      },
      urlLists: [
        ['a'],
        ['a', 'b'],
      ],
      throwOnUrlCall: 2,
    );
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.outcome, ConsentOutcome.notHandled);
    expect(run.phases.keys,
        containsAll([ConsentPhase.before, ConsentPhase.afterReject]));
    expect(run.phases.containsKey(ConsentPhase.afterAccept), isFalse);
  });
}
