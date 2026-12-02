import 'package:flutter_test/flutter_test.dart';
import 'package:view_source_vibe/models/inspection/consent_run.dart';
import 'package:view_source_vibe/models/settings.dart';
import 'package:view_source_vibe/services/consent_runner.dart';

class FakeConsentPage implements ConsentPage {
  /// Result per op; a missing op returns null.
  final Map<String, Map<String, dynamic>?> results;
  final List<List<String>> urlLists;

  /// `performance.timeOrigin` per resources call (parallel to [urlLists]);
  /// empty means the page does not report it.
  final List<double?> origins;
  final List<String> cookies;
  final String? throwOnOp;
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
    this.origins = const [],
    this.cookies = const [],
    this.throwOnOp,
    this.urlsError,
    this.throwOnUrlCall,
    this.onConsent,
    this.currentUrl,
  });

  @override
  Future<Map<String, dynamic>?> consent(String op) async {
    ops.add(op);
    onConsent?.call(op);
    if (op == throwOnOp) throw StateError('$op boom');
    return results[op];
  }

  @override
  Future<PageResources> resources() async {
    if (urlsError != null) throw urlsError!;
    if (_urlCall == throwOnUrlCall) throw StateError('late boom');
    final i = _urlCall < urlLists.length ? _urlCall : urlLists.length - 1;
    final origin = origins.isEmpty
        ? null
        : origins[_urlCall < origins.length ? _urlCall : origins.length - 1];
    _urlCall++;
    return (urls: urlLists[i], timeOrigin: origin);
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
        ['a', 'fb'],
      ],
      origins: [1, 1, 2],
    );
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.phases[ConsentPhase.afterAccept]!.requests, ['a', 'fb']);
    expect(run.outcome, ConsentOutcome.handled);
  });

  test('a reload after the reject counts every URL for that phase', () async {
    final page = FakeConsentPage(
      results: {'probe': _r(), 'reject': _r(), 'check': _r(answered: true)},
      urlLists: [
        ['a'],
        ['a', 'fb'],
      ],
      origins: [1, 2],
    );
    final run = await runner(page).run(ConsentMode.rejectAll, pageUrl);
    expect(run.phases[ConsentPhase.afterReject]!.requests, ['a', 'fb']);
  });

  test('without a time origin a lost first URL still means a reload', () async {
    final page = FakeConsentPage(
      results: {'probe': _r(), 'reject': _r(), 'check': _r(answered: true)},
      urlLists: [
        ['a'],
        ['x', 'fb'],
      ],
    );
    final run = await runner(page).run(ConsentMode.rejectAll, pageUrl);
    expect(run.phases[ConsentPhase.afterReject]!.requests, ['x', 'fb']);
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

  test('no banner at all is not needed', () async {
    final page = FakeConsentPage(results: {
      'probe': _r(tool: null, present: false, method: null, ok: false),
      'reject': _r(tool: null, present: false, method: null, ok: false),
    });
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.outcome, ConsentOutcome.notNeeded);
    expect(run.note, 'no cookie banner found');
    expect(page.ops.contains('accept'), isFalse);
  });

  test('a banner that was seen but not answered is not handled', () async {
    final page = FakeConsentPage(results: {
      'probe': _r(tool: null, present: false, method: 'button'),
      'reject': _r(tool: null, present: false, method: null, ok: false),
    });
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.outcome, ConsentOutcome.notHandled);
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
    expect(run.outcome, ConsentOutcome.notNeeded);
    expect(run.note, 'no cookie banner found');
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
        ['a', 'y'],
        ['a', 'y', 'fb'],
      ],
      origins: [1, 2, 2],
    );
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.phases[ConsentPhase.afterReject]!.requests, ['a', 'y']);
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

  test('a reject on an already answered page is not confirmed', () async {
    final page = FakeConsentPage(results: {
      'probe': _r(answered: true),
      'reject': _r(answered: true),
      'check': _r(answered: true),
    });
    final run = await runner(page).run(ConsentMode.rejectAll, pageUrl);
    expect(run.alreadyAnswered, isTrue);
    expect(run.steps.single.confirmed, isFalse);
    expect(run.rejectConfirmed, isFalse);
    expect(run.note, 'consent existed before; reject not verifiable');
  });

  test('the already-answered note is kept next to a later note', () async {
    final page = FakeConsentPage(results: {
      'probe': _r(answered: true),
      'reject': _r(answered: true),
      'accept': _r(ok: false),
      'check': _r(answered: true),
    });
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(run.outcome, ConsentOutcome.partial);
    expect(run.note,
        'consent existed before; reject not verifiable; accept not possible');
  });

  test('navigation before an action stops the run', () async {
    late FakeConsentPage page;
    page = FakeConsentPage(
      results: {
        'probe': _r(),
        'reject': _r(),
        'accept': _r(),
        'check': _r(answered: true),
      },
      currentUrl: pageUrl,
      onConsent: (op) {
        if (op == 'check') {
          page.currentUrl = Uri.parse('https://example.com/other');
        }
      },
    );
    final run = await runner(page).run(ConsentMode.compare, pageUrl);
    expect(page.ops.contains('accept'), isFalse);
    expect(run.outcome, ConsentOutcome.partial);
    expect(run.note, 'site navigated away');
    expect(run.steps.single.action, ConsentAction.reject);
  });

  test('a throw after a successful action keeps the step', () async {
    final page = FakeConsentPage(
      results: {'probe': _r(), 'reject': _r()},
      throwOnOp: 'check',
    );
    final run = await runner(page).run(ConsentMode.rejectAll, pageUrl);
    expect(run.outcome, ConsentOutcome.notHandled);
    expect(run.steps.single.action, ConsentAction.reject);
    expect(run.steps.single.confirmed, isFalse);
  });
}
