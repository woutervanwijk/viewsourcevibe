import 'package:flutter_test/flutter_test.dart';
import 'package:view_source_vibe/models/inspection/consent_run.dart';
import 'package:view_source_vibe/models/inspection/observed.dart';
import 'package:view_source_vibe/models/inspection/page_inspection.dart';
import 'package:view_source_vibe/models/settings.dart';
import 'package:view_source_vibe/services/derive/block_page.dart';
import 'package:view_source_vibe/services/derive/consent_phases.dart';
import 'package:view_source_vibe/services/derive/cookies_view.dart';
import 'package:view_source_vibe/services/derive/detections_view.dart';
import 'package:view_source_vibe/services/derive/divergences.dart';
import 'package:view_source_vibe/services/derive/inspection_summary.dart';
import 'package:view_source_vibe/services/derive/probe_general.dart';
import 'package:view_source_vibe/services/derive/security_audit.dart';
import 'package:view_source_vibe/services/detection/engine.dart';
import 'package:view_source_vibe/services/sovereignty_service.dart';

import '../fixtures/inspection/bot_blocked.dart';
import '../fixtures/inspection/builders.dart';
import '../fixtures/inspection/full_page.dart';
import '../fixtures/inspection/trackers.dart';
import 'fixtures.dart';

SummaryInputs inputsFor(
  PageInspection p, {
  List<Detection> detections = const [],
  BlockPage? blockPage,
  Observed<SecurityModel>? security,
  Observed<SovereigntyReport>? sovereignty,
  List<Divergence> divergences = const [],
  ConsentPhasesView? consent,
}) {
  final complete = p.target is! NoTarget;
  return SummaryInputs(
    inspection: p,
    general: deriveGeneral(p, divergences: divergences),
    security: security ?? deriveSecurity(p, now: DateTime.utc(2026, 1, 1)),
    cookies: deriveCookiesView(p, now: DateTime.utc(2026, 1, 1)),
    detections: DetectionsView(
      detections: detections,
      scanning: false,
      failure: null,
      sources: CheckedSources(
          complete ? const ['server HTML'] : const [], const [], false),
    ),
    sovereignty: sovereignty ??
        const Unavailable(UnavailableReason.notApplicable, 'none'),
    blockPage: blockPage,
    divergences: divergences,
    consent: consent,
  );
}

Detection det(String name, {int requests = 0}) =>
    Detection(entityNamed(name)!)..requests = requests;

Observed<SecurityModel> securityWith(List<SecurityCheck> checks) => Present(
    SecurityModel(
      audit:
          Present(SecurityAudit(checks, const []), source: DataSource.server),
      csp: const Unavailable(UnavailableReason.notApplicable),
      certificate: const Unavailable(UnavailableReason.notApplicable),
      tlsWarning: null,
    ),
    source: DataSource.server);

void main() {
  test('trackers are reported with names and severity', () {
    final s = deriveSummary(inputsFor(trackerPage(), detections: [
      det('Google Ads', requests: 2),
      det('Google Analytics', requests: 1),
    ]));
    final f = s.findings.firstWhere((f) => f.id == 'trackers');
    expect(f.severity, FindingSeverity.high);
    expect(f.title, '2 tracker(s): Google Ads, Google Analytics');
    expect(f.tab, 'privacy');
    expect(s.facts['trackers'], 2);
    expect(s.facts['trackerNames'], ['Google Ads', 'Google Analytics']);
  });

  test('more than three trackers are cut with a count', () {
    final s = deriveSummary(inputsFor(trackerPage(), detections: [
      det('Google Ads', requests: 1),
      det('Meta Pixel', requests: 1),
      det('Hotjar', requests: 1),
      det('Google Analytics', requests: 1),
      det('Microsoft Clarity', requests: 1),
    ]));
    final f = s.findings.firstWhere((f) => f.id == 'trackers');
    expect(f.title, '5 tracker(s): Google Ads, Meta Pixel, Hotjar (+2)');
  });

  test('tracking with a consent tool present is pre-consent tracking', () {
    final s = deriveSummary(inputsFor(trackerPage(), detections: [
      det('Google Ads', requests: 2),
      det('Cookiebot', requests: 1),
    ]));
    final f = s.findings.firstWhere((f) => f.id == 'pre-consent');
    expect(f.severity, FindingSeverity.high);
    expect(f.title, '1 tracker(s) active while Cookiebot is present');
    expect(s.facts['consentTool'], 'Cookiebot');
  });

  test('advertising cookies are counted, not judged', () {
    const url = 'https://ads.test/';
    final s = deriveSummary(inputsFor(inspection(
        server: serverSnap(
            url: url, setCookies: ['_fbp=1; Secure', '_gcl_au=1; Secure']),
        browser: browserSnap(url: url, cookies: const []))));
    final f = s.findings.firstWhere((f) => f.id == 'ad-cookies');
    expect(f.severity, FindingSeverity.medium);
    expect(f.title, '2 advertising cookie(s) set');
  });

  test('a page that did not load is a high finding', () {
    final s = deriveSummary(inputsFor(PageInspection(
      generation: 1,
      target: UrlTarget(Uri.parse('https://dead.test/')),
      server: const Failed('Failed host lookup'),
      browser: const Unavailable(UnavailableReason.notApplicable, 'none'),
      file: const Unavailable(UnavailableReason.notApplicable),
    )));
    final f = s.findings.first;
    expect(f.id, 'not-loaded');
    expect(f.severity, FindingSeverity.high);
    expect(f.title, 'The page did not load');
    expect(f.tab, 'probe');
  });

  test('a block page hides content findings', () {
    final s = deriveSummary(inputsFor(botBlocked(),
        blockPage: const BlockPage(status: 403, byMarker: true),
        detections: [det('Google Ads', requests: 2)]));
    expect(s.findings.first.id, 'block-page');
    expect(s.findings.first.title, startsWith('Not the site: '));
    expect(s.findings.map((f) => f.id), isNot(contains('trackers')));
    expect(s.facts['blocked'], isTrue);
    expect(s.facts['trackers'], isNull);
  });

  test('unknown facts are null, never 0', () {
    final s = deriveSummary(inputsFor(const PageInspection.empty()));
    expect(s.findings, isEmpty);
    expect(s.facts.keys, summaryFactKeys);
    expect(s.facts['requests'], isNull);
    expect(s.facts['securityHeadersPct'], isNull);
    expect(s.facts['trackers'], isNull);
    expect(s.facts['blocked'], isNull);
  });

  test('findings are sorted by severity, then rule order', () {
    final s = deriveSummary(inputsFor(trackerPage(),
        detections: [det('Google Ads', requests: 1)],
        security: securityWith(const [
          SecurityCheck('HSTS', true, false, ''),
          SecurityCheck('CSP', true, false, ''),
        ])));
    final ids = s.findings.map((f) => f.id).toList();
    expect(ids, containsAll(['trackers', 'security-headers']));
    final sev = s.findings.map((f) => f.severity.index).toList();
    expect(sev, [...sev]..sort());
    expect(s.top.length, lessThanOrEqualTo(5));
  });

  test('security headers name what is missing', () {
    final s = deriveSummary(inputsFor(fullPage(),
        security: securityWith(const [
          SecurityCheck('HSTS', true, false, ''),
          SecurityCheck('CSP', true, false, ''),
          SecurityCheck('Frames', true, true, ''),
          SecurityCheck('No Sniff', true, true, ''),
          SecurityCheck('Referrer', true, true, ''),
          SecurityCheck('Permissions', true, true, ''),
        ])));
    final f = s.findings.firstWhere((f) => f.id == 'security-headers');
    expect(f.title, 'Security headers: 67% (missing: HSTS, CSP)');
    expect(f.severity, FindingSeverity.low);
    expect(s.facts['securityHeadersPct'], 67);
  });

  test('titles never say unknown and toJson is plain data', () {
    final s = deriveSummary(
        inputsFor(trackerPage(), detections: [det('Google Ads', requests: 1)]));
    for (final f in s.findings) {
      expect(f.title.toLowerCase(), isNot(contains('unknown')));
    }
    final j = s.toJson();
    expect((j['findings'] as List).first, isA<Map<String, Object?>>());
    expect((j['facts'] as Map).keys, summaryFactKeys);
  });

  test('plain http is a high finding', () {
    final p = urlInspection(
      url: 'http://old.example.org/',
      serverResult: server(serverSnapshot(
          url: 'http://old.example.org/',
          hops: [hop('http://old.example.org/', 200)],
          body: '<html></html>')),
      browserResult: const Pending(),
    );
    final s = deriveSummary(inputsFor(p));
    expect(s.findings.first.id, 'no-https');
    expect(s.facts['finalUrl'], 'http://old.example.org/');
    expect(s.facts['status'], 200);
  });

  group('consent', () {
    const ga = 'https://www.google-analytics.com/g/collect?v=2&tid=G-1';
    const fb = 'https://connect.facebook.net/en_US/sdk.js';

    ConsentStep step(ConsentAction a,
            {bool confirmed = true, ConsentMethod m = ConsentMethod.button}) =>
        ConsentStep(
            action: a, method: m, confirmed: confirmed, at: DateTime(2026));

    ConsentPhaseData data(List<String> requests) =>
        ConsentPhaseData(requests: requests, cookies: const []);

    InspectionSummary summaryFor(ConsentRun run) {
      final p = inspection(browser: browserSnap(dom: '<html></html>'))
          .copyWith(consent: Present(run, source: DataSource.browser));
      return deriveSummary(inputsFor(p, consent: deriveConsentPhases(p)));
    }

    InspectionSummary summaryWithDetections(
        ConsentRun run, List<Detection> detections) {
      final p = inspection(browser: browserSnap(dom: '<html></html>'))
          .copyWith(consent: Present(run, source: DataSource.browser));
      return deriveSummary(
          inputsFor(p, detections: detections, consent: deriveConsentPhases(p)));
    }

    Finding? find(InspectionSummary s, String id) =>
        s.findings.where((f) => f.id == id).firstOrNull;

    test('trackers before consent are a medium finding with facts', () {
      final s = summaryFor(ConsentRun(
        mode: ConsentMode.leaveAlone,
        tool: 'Cookiebot',
        outcome: ConsentOutcome.notNeeded,
        phases: {
          ConsentPhase.before: data([ga])
        },
      ));
      final f = find(s, 'trackers-before-consent')!;
      expect(f.severity, FindingSeverity.medium);
      expect(f.title, '1 tracker(s) load before any consent');
      expect(f.tab, 'privacy');
      expect(s.facts['trackersBeforeConsent'], 1);
      expect(s.facts['trackersBeforeConsentNames'], ['Google Analytics']);
      expect(s.facts['consentTool'], 'Cookiebot');
      expect(s.facts['consentAction'], 'none');
      expect(s.facts['consentMethod'], isNull);
      expect(s.facts['consentConfirmed'], isNull);
      expect(s.facts['consentOutcome'], 'notNeeded');
      expect(s.facts['trackersAfterReject'], isNull);
      expect(s.facts['trackersAfterAccept'], isNull);
    });

    test('no trackers before consent: no finding, count 0', () {
      final s = summaryFor(ConsentRun(
        mode: ConsentMode.leaveAlone,
        tool: 'Cookiebot',
        outcome: ConsentOutcome.notNeeded,
        phases: {ConsentPhase.before: data(const [])},
      ));
      expect(find(s, 'trackers-before-consent'), isNull);
      expect(s.facts['trackersBeforeConsent'], 0);
    });

    test('no banner seen: before-consent facts are null', () {
      final s = summaryFor(ConsentRun(
        mode: ConsentMode.leaveAlone,
        outcome: ConsentOutcome.notNeeded,
        phases: {
          ConsentPhase.before: data([ga])
        },
      ));
      expect(find(s, 'trackers-before-consent'), isNull);
      expect(s.facts['trackersBeforeConsent'], isNull);
      expect(s.facts['trackersBeforeConsentNames'], isNull);
    });

    test('a confirmed reject with a tracker still active is high', () {
      final s = summaryFor(ConsentRun(
        mode: ConsentMode.rejectAll,
        tool: 'Axeptio',
        steps: [step(ConsentAction.reject, m: ConsentMethod.api)],
        outcome: ConsentOutcome.handled,
        phases: {
          ConsentPhase.before: data([ga]),
          ConsentPhase.afterReject: data([ga]),
        },
      ));
      final f = find(s, 'trackers-despite-reject')!;
      expect(f.severity, FindingSeverity.high);
      expect(f.title, '1 tracker(s) stay active although consent was refused');
      expect(f.tab, 'privacy');
      expect(s.facts['consentAction'], 'reject');
      expect(s.facts['consentMethod'], 'api');
      expect(s.facts['consentConfirmed'], true);
      expect(s.facts['trackersAfterReject'], 1);
      expect(s.facts['trackersAfterRejectNames'], ['Google Analytics']);
      expect(s.facts['trackersAfterAccept'], isNull);
    });

    test('an unconfirmed reject gives no finding and no count', () {
      final s = summaryFor(ConsentRun(
        mode: ConsentMode.rejectAll,
        tool: 'Axeptio',
        steps: [step(ConsentAction.reject, confirmed: false)],
        outcome: ConsentOutcome.partial,
        phases: {
          ConsentPhase.before: data([ga]),
          ConsentPhase.afterReject: data([ga]),
        },
      ));
      expect(find(s, 'trackers-despite-reject'), isNull);
      expect(s.facts['trackersAfterReject'], isNull);
      expect(s.facts['trackersAfterRejectNames'], isNull);
      expect(s.facts['consentConfirmed'], false);
    });

    test('a confirmed reject that cleaned up has no finding, count 0', () {
      final s = summaryFor(ConsentRun(
        mode: ConsentMode.rejectAll,
        tool: 'Axeptio',
        steps: [step(ConsentAction.reject)],
        outcome: ConsentOutcome.handled,
        phases: {
          ConsentPhase.before: data([ga]),
          ConsentPhase.afterReject: data(const []),
        },
      ));
      expect(find(s, 'trackers-despite-reject'), isNull);
      expect(s.facts['trackersAfterReject'], 0);
    });

    test('compare run: reject and accept facts', () {
      final s = summaryFor(ConsentRun(
        mode: ConsentMode.compare,
        tool: 'Didomi',
        steps: [
          step(ConsentAction.reject),
          step(ConsentAction.accept, confirmed: false),
        ],
        outcome: ConsentOutcome.partial,
        phases: {
          ConsentPhase.before: data([ga]),
          ConsentPhase.afterReject: data(const []),
          ConsentPhase.afterAccept: data([ga, fb]),
        },
      ));
      expect(s.facts['consentAction'], 'compare');
      expect(s.facts['consentMethod'], 'button');
      expect(s.facts['consentConfirmed'], false);
      expect(s.facts['consentOutcome'], 'partial');
      expect(s.facts['trackersBeforeConsent'], 1);
      expect(s.facts['trackersAfterReject'], 0);
      expect(s.facts['trackersAfterAccept'], 1);
      expect(s.facts['trackersAfterAcceptNames'], ['Facebook']);
    });

    test('the banner could not be answered is low', () {
      final run = ConsentRun(
        mode: ConsentMode.rejectAll,
        tool: 'Cookiebot',
        outcome: ConsentOutcome.notHandled,
      );
      final f = find(summaryFor(run), 'consent-not-handled')!;
      expect(f.severity, FindingSeverity.low);
      expect(f.title, 'The cookie banner could not be answered');
      expect(f.tab, 'privacy');
      final leave = ConsentRun(
          mode: ConsentMode.leaveAlone,
          tool: 'Cookiebot',
          outcome: ConsentOutcome.notHandled);
      expect(find(summaryFor(leave), 'consent-not-handled'), isNull);
    });

    test('consent already given is medium; before-consent facts are null', () {
      final s = summaryFor(ConsentRun(
        mode: ConsentMode.leaveAlone,
        tool: 'Cookiebot',
        alreadyAnswered: true,
        outcome: ConsentOutcome.notNeeded,
        phases: {
          ConsentPhase.before: data([ga])
        },
      ));
      final f = find(s, 'consent-already-given')!;
      expect(f.severity, FindingSeverity.medium);
      expect(f.title, 'Consent was already given earlier in this browser');
      expect(find(s, 'trackers-before-consent'), isNull);
      expect(s.facts['trackersBeforeConsent'], isNull);
    });

    test('without a consent run all consent facts are null', () {
      final s = deriveSummary(inputsFor(inspection(browser: browserSnap())));
      for (final k in [
        'consentAction',
        'consentMethod',
        'consentConfirmed',
        'consentOutcome',
        'trackersBeforeConsent',
        'trackersBeforeConsentNames',
        'trackersAfterReject',
        'trackersAfterRejectNames',
        'trackersAfterAccept',
        'trackersAfterAcceptNames',
      ]) {
        expect(s.facts.containsKey(k), isTrue, reason: k);
        expect(s.facts[k], isNull, reason: k);
      }
    });

    test('a run with a banner replaces the whole-page pre-consent finding', () {
      final s = summaryWithDetections(
        ConsentRun(
          mode: ConsentMode.compare,
          tool: 'Didomi',
          steps: [
            step(ConsentAction.reject),
            step(ConsentAction.accept),
          ],
          outcome: ConsentOutcome.handled,
          phases: {
            ConsentPhase.before: data(const []),
            ConsentPhase.afterAccept: data([ga]),
          },
        ),
        [det('Google Analytics', requests: 1), det('Cookiebot', requests: 1)],
      );
      expect(find(s, 'pre-consent'), isNull);
      expect(find(s, 'trackers-before-consent'), isNull);
    });

    test('consent already given: no pre-consent, but its own finding', () {
      final s = summaryWithDetections(
        ConsentRun(
          mode: ConsentMode.leaveAlone,
          tool: 'Cookiebot',
          alreadyAnswered: true,
          outcome: ConsentOutcome.notNeeded,
          phases: {
            ConsentPhase.before: data([ga])
          },
        ),
        [det('Google Analytics', requests: 1), det('Cookiebot', requests: 1)],
      );
      expect(find(s, 'pre-consent'), isNull);
      expect(find(s, 'consent-already-given'), isNotNull);
    });

    test('without a consent run pre-consent still fires', () {
      final s = deriveSummary(inputsFor(trackerPage(), detections: [
        det('Google Ads', requests: 2),
        det('Cookiebot', requests: 1),
      ]));
      expect(find(s, 'pre-consent'), isNotNull);
    });
  });
}
