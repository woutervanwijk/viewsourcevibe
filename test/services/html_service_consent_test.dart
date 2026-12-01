import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:view_source_vibe/models/inspection/browser_snapshot.dart';
import 'package:view_source_vibe/models/inspection/consent_run.dart';
import 'package:view_source_vibe/models/inspection/observed.dart';
import 'package:view_source_vibe/models/inspection/page_inspection.dart';
import 'package:view_source_vibe/models/settings.dart';
import 'package:view_source_vibe/services/batch_runner.dart';
import 'package:view_source_vibe/services/consent_runner.dart';
import 'package:view_source_vibe/services/derive/network_quiet.dart';
import 'package:view_source_vibe/services/html_service.dart';
import 'package:view_source_vibe/services/inspection_store.dart';

import 'html_service_browser_sync_test.dart' show payload;
import 'html_service_lifecycle_test.dart'
    show FakeServerFetcher, FakeBrowserLoader, okSnapshot;

/// A page with a banner: every op answers ok. [gate], when set, holds the
/// first call until it completes.
class FakeConsentPage implements ConsentPage {
  final ops = <String>[];
  Completer<void>? gate;
  Uri? url;

  @override
  Future<Map<String, dynamic>?> consent(String op) async {
    ops.add(op);
    final g = gate;
    if (g != null) {
      gate = null;
      await g.future;
    }
    return {
      'tool': 'Didomi',
      'method': 'api',
      'present': true,
      'answered': op != 'probe',
      'ok': true
    };
  }

  @override
  Future<List<String>> resourceUrls() async => ['https://a.test/app.js'];

  @override
  Future<List<String>> cookieNames() async => const [];

  @override
  Future<void> waitQuiet(Duration cap) async {}

  @override
  Uri? get currentUrl => url;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeServerFetcher fetcher;
  late FakeBrowserLoader loader;
  late InspectionStore store;
  late FakeConsentPage page;
  late List<Uri> cleared;
  late int loadsAtFirstClear;
  late Future<Object?> Function(String url) collect;
  late List<String> collectCalls;
  late HtmlService service;

  HtmlService make({ConsentMode setting = ConsentMode.leaveAlone}) {
    final s = HtmlService(
      store: store,
      serverFetcher: fetcher,
      browserLoader: loader,
      metadataExtractor: (html, baseUrl, {headers}) async => {},
      browserCollect: (url) {
        collectCalls.add(url);
        return collect(url);
      },
      nativeCookies: (url) async => throw UnsupportedError('none'),
      clearSiteData: (url) async {
        if (cleared.isEmpty) loadsAtFirstClear = loader.calls.length;
        cleared.add(url);
      },
      browserPlatform: BrowserPlatform.macos,
      browserPoll: NetworkQuietPolicy.off,
      lateCollectDelay: const Duration(milliseconds: 10),
      spaSettleDelay: Duration.zero,
      consentPage: page,
    );
    s.setAppSettings(AppSettings()
      ..useBrowserByDefault = true
      ..consentMode = setting);
    return s;
  }

  setUp(() {
    fetcher = FakeServerFetcher();
    loader = FakeBrowserLoader();
    store = InspectionStore();
    page = FakeConsentPage();
    cleared = [];
    loadsAtFirstClear = -1;
    collectCalls = [];
    collect = (url) async => payload(url: url);
    service = make();
  });
  tearDown(() => service.dispose());

  /// Loads [url] as the user, answers the server and lets the browser
  /// finish (polling off: settled right after the sync).
  Future<void> loadAndSettle(String url, {ConsentMode? mode}) async {
    await service.loadUrl(url, consentMode: mode);
    fetcher.pending.last.complete(okSnapshot(url, '<p>'));
    await pumpEventQueue();
    await service.syncWebViewState(url);
    await pumpEventQueue();
  }

  ConsentRun? run() {
    final c = store.current.consent;
    return c is Present<ConsentRun> ? c.value : null;
  }

  group('clearing before a user-started load', () {
    test('user-started load with acceptAll clears site data first', () async {
      await service.loadUrl('https://a.test/',
          consentMode: ConsentMode.acceptAll);
      expect(cleared, [Uri.parse('https://a.test/')]);
      expect(loadsAtFirstClear, 0, reason: 'cleared before the browser load');
      expect(loader.calls, [Uri.parse('https://a.test/')]);
    });

    test('leaveAlone does not clear', () async {
      await service.loadUrl('https://a.test/');
      expect(cleared, isEmpty);
      expect(loader.calls, [Uri.parse('https://a.test/')]);
    });

    test('the setting is used when no mode is given', () async {
      service.dispose();
      service = make(setting: ConsentMode.rejectAll);
      await service.loadUrl('https://a.test/');
      expect(cleared, [Uri.parse('https://a.test/')]);
    });

    test('the previous site\'s redirect hosts are not cleared', () async {
      await loadAndSettle('https://old.test/');
      await service.loadUrl('https://a.test/',
          consentMode: ConsentMode.compare);
      expect(cleared, [Uri.parse('https://a.test/')]);
    });
  });

  group('consent step', () {
    test('runs once after the browser settled and stores the run', () async {
      await loadAndSettle('https://a.test/', mode: ConsentMode.acceptAll);
      expect(page.ops, ['probe', 'accept', 'check']);
      expect(run()!.mode, ConsentMode.acceptAll);
      expect(run()!.outcome, ConsentOutcome.handled);
      expect(service.consentRunning, isFalse);

      // A later sync of the same page does not run it again.
      await service.syncWebViewState('https://a.test/');
      await pumpEventQueue();
      expect(page.ops, ['probe', 'accept', 'check']);
    });

    test('triggers the late collect afterwards', () async {
      await loadAndSettle('https://a.test/', mode: ConsentMode.acceptAll);
      final before = collectCalls.length;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await pumpEventQueue();
      expect(collectCalls.length, greaterThan(before));
    });

    test('leaveAlone still probes', () async {
      await loadAndSettle('https://a.test/');
      expect(page.ops, ['probe']);
      expect(run()!.outcome, ConsentOutcome.notNeeded);
      expect(run()!.tool, 'Didomi');
    });

    test('a link click never runs it: consent is not run', () async {
      await loadAndSettle('https://a.test/');
      page.ops.clear();
      service.beginBrowserNavigation('https://a.test/other');
      expect(store.current.consent, isA<Unavailable<ConsentRun>>());
      await service.syncWebViewState('https://a.test/other');
      await pumpEventQueue();
      expect(page.ops, isEmpty);
      expect(store.current.consent, isA<Unavailable<ConsentRun>>());
    });

    test('back navigation never runs it and clears nothing', () async {
      await loadAndSettle('https://a.test/', mode: ConsentMode.compare);
      // Within a second a new page counts as a redirect (not stacked).
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await loadAndSettle('https://b.test/', mode: ConsentMode.compare);
      cleared.clear();
      page.ops.clear();
      await service.goBack();
      expect((store.current.target as UrlTarget).url.host, 'a.test');
      expect(cleared, isEmpty);
      expect(store.current.consent, isA<Unavailable<ConsentRun>>());
    });

    test('a failed load ends it as Failed', () async {
      await service.loadUrl('https://a.test/');
      expect(store.current.consent, isA<Pending<ConsentRun>>());
      service.handleWebViewError('net::ERR_NAME_NOT_RESOLVED');
      expect(store.current.consent, isA<Failed<ConsentRun>>());
    });

    test('a browser that returned no page ends it as Failed', () async {
      collect = (url) async => throw StateError('no page');
      await service.loadUrl('https://a.test/');
      await service.syncWebViewState('https://a.test/');
      await pumpEventQueue();
      expect(store.current.consent, isA<Failed<ConsentRun>>());
    });

    test('source-first: not run until the browser loads it', () async {
      service.setAppSettings(AppSettings()..useBrowserByDefault = false);
      final load = service.loadUrl('https://a.test/');
      await pumpEventQueue();
      expect(store.current.consent, isA<Unavailable<ConsentRun>>());
      fetcher.pending.last.complete(okSnapshot('https://a.test/', '<p>'));
      await load;
    });

    test('a redirect during the load carries the step to the final page',
        () async {
      await service.loadUrl('https://a.test/',
          consentMode: ConsentMode.rejectAll);
      await service.syncWebViewState('https://www.b.test/');
      await pumpEventQueue();
      expect((store.current.target as UrlTarget).url.host, 'www.b.test');
      expect(page.ops, ['probe', 'reject', 'check']);
      expect(run()!.mode, ConsentMode.rejectAll);
    });

    test('consentRunning is listed as pending while the run is busy', () async {
      final gate = page.gate = Completer<void>();
      await loadAndSettle('https://a.test/', mode: ConsentMode.acceptAll);
      expect(service.consentRunning, isTrue);
      expect(pendingAnalyses(service), contains('consent'));
      expect(store.current.consent, isA<Pending<ConsentRun>>());
      gate.complete();
      await pumpEventQueue();
      expect(service.consentRunning, isFalse);
      expect(pendingAnalyses(service), isNot(contains('consent')));
      expect(run(), isNotNull);
    });

    test('a same-URL reload while running joins the run', () async {
      final gate = page.gate = Completer<void>();
      await loadAndSettle('https://a.test/', mode: ConsentMode.acceptAll);
      final firstGen = store.current.generation;
      expect(service.consentRunning, isTrue);

      await loadAndSettle('https://a.test/#top', mode: ConsentMode.acceptAll);
      expect(store.current.generation, greaterThan(firstGen));
      expect(store.current.consent, isA<Pending<ConsentRun>>());

      gate.complete();
      await pumpEventQueue();
      expect(page.ops.where((o) => o == 'probe'), hasLength(1),
          reason: 'no second run');
      expect(run(), isNotNull);
    });

    test('a different URL while running gets its own run afterwards', () async {
      final gate = page.gate = Completer<void>();
      await loadAndSettle('https://a.test/', mode: ConsentMode.acceptAll);
      await loadAndSettle('https://b.test/', mode: ConsentMode.acceptAll);
      expect(store.current.consent, isA<Pending<ConsentRun>>());
      gate.complete();
      await pumpEventQueue();
      expect(page.ops.where((o) => o == 'probe'), hasLength(2));
      expect(run(), isNotNull);
      expect(service.consentRunning, isFalse);
    });

    test('without a browser view it is not run', () async {
      service.dispose();
      service = HtmlService(
        store: store,
        serverFetcher: fetcher,
        browserLoader: loader,
        metadataExtractor: (html, baseUrl, {headers}) async => {},
        browserCollect: (url) => collect(url),
        nativeCookies: (url) async => throw UnsupportedError('none'),
        browserPlatform: BrowserPlatform.macos,
        browserPoll: NetworkQuietPolicy.off,
        spaSettleDelay: Duration.zero,
      )..setAppSettings(AppSettings()..useBrowserByDefault = true);
      await loadAndSettle('https://a.test/');
      expect(store.current.consent, isA<Unavailable<ConsentRun>>());
      expect(service.consentRunning, isFalse);
    });
  });
}
