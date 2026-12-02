import 'package:flutter_test/flutter_test.dart';
import 'package:view_source_vibe/models/inspection/consent_run.dart';
import 'package:view_source_vibe/models/inspection/observed.dart';
import 'package:view_source_vibe/models/settings.dart';
import 'package:view_source_vibe/services/html_service.dart';
import 'package:view_source_vibe/services/inspection_store.dart';
import 'package:view_source_vibe/widgets/privacy_view.dart';

import '../fixtures/inspection/pump.dart';
import '../fixtures/inspection/trackers.dart';

const _ga = 'https://www.google-analytics.com/g/collect?v=2&tid=G-1';
const _fb = 'https://connect.facebook.net/en_US/sdk.js';

ConsentStep _step(ConsentAction a,
        {ConsentMethod method = ConsentMethod.api, bool confirmed = true}) =>
    ConsentStep(
        action: a, method: method, confirmed: confirmed, at: DateTime(2026));

ConsentPhaseData _data(List<String> requests) =>
    ConsentPhaseData(requests: requests, cookies: const []);

void main() {
  late HtmlService service;

  Future<void> show(WidgetTester tester, ConsentRun run) async {
    final store = seedStore(InspectionStore(), trackerPage());
    store.applyConsent(
        store.current.generation, Present(run, source: DataSource.browser));
    service = makeService(store);
    addTearDown(service.dispose);
    await pumpWithProviders(tester,
        service: service, child: const PrivacyView());
    await tester.pump();
  }

  ConsentRun compare({bool keepsRunning = true}) => ConsentRun(
        mode: ConsentMode.compare,
        tool: 'Tarteaucitron',
        steps: [
          _step(ConsentAction.reject),
          _step(ConsentAction.accept, method: ConsentMethod.button),
        ],
        outcome: ConsentOutcome.handled,
        phases: {
          ConsentPhase.before: _data([_ga]),
          ConsentPhase.afterReject: _data(keepsRunning ? [_ga] : const []),
          ConsentPhase.afterAccept: _data([_fb]),
        },
      );

  testWidgets('a compare run shows the card and the three groups',
      (tester) async {
    await show(tester, compare());
    expect(find.text('Cookie banner'), findsOneWidget);
    expect(find.text('Tarteaucitron'), findsOneWidget);
    expect(find.text('Rejected, then accepted'), findsOneWidget);
    expect(find.text("Rejected via the tool's API: confirmed"), findsOneWidget);
    expect(find.text('Accepted by clicking its button: confirmed'),
        findsOneWidget);
    expect(find.textContaining('Before you chose'), findsOneWidget);
    expect(find.textContaining('Loaded although you refused'), findsOneWidget);
    expect(find.textContaining('After you accepted'), findsOneWidget);
    expect(find.text('kept running after you refused'), findsWidgets);
  });

  testWidgets('an unconfirmed reject: no red tag, its own group',
      (tester) async {
    await show(
        tester,
        ConsentRun(
          mode: ConsentMode.rejectAll,
          steps: [_step(ConsentAction.reject, confirmed: false)],
          outcome: ConsentOutcome.handled,
          phases: {
            ConsentPhase.before: _data([_ga]),
            ConsentPhase.afterReject: _data([_ga, _fb]),
          },
        ));
    expect(find.text('kept running after you refused'), findsNothing);
    expect(find.textContaining('Loaded although you refused'), findsNothing);
    expect(find.textContaining('After your refusal (not confirmed)'),
        findsOneWidget);
  });

  testWidgets('trackers the phases did not record are still listed',
      (tester) async {
    await show(
        tester,
        ConsentRun(
          mode: ConsentMode.rejectAll,
          steps: [_step(ConsentAction.reject)],
          outcome: ConsentOutcome.handled,
          phases: {
            ConsentPhase.before: _data([_ga]),
            ConsentPhase.afterReject: _data(const []),
          },
        ));
    expect(find.textContaining('Other trackers on this page'), findsOneWidget);
    expect(find.text('Meta Pixel'), findsOneWidget);
  });

  testWidgets('no red group when nothing survived the refusal', (tester) async {
    await show(tester, compare(keepsRunning: false));
    expect(find.textContaining('Before you chose'), findsOneWidget);
    expect(find.textContaining('Loaded although you refused'), findsNothing);
    expect(find.textContaining('After you accepted'), findsOneWidget);
  });

  testWidgets('Leave alone on an answered browser: card and warning, no groups',
      (tester) async {
    await show(
        tester,
        const ConsentRun(
            mode: ConsentMode.leaveAlone,
            tool: 'Tarteaucitron',
            alreadyAnswered: true,
            outcome: ConsentOutcome.notNeeded));
    expect(find.text('Cookie banner'), findsOneWidget);
    expect(find.textContaining('Consent was already given earlier'),
        findsOneWidget);
    expect(find.textContaining('Before you chose'), findsNothing);
    expect(find.textContaining('After you accepted'), findsNothing);
  });

  testWidgets('without a consent run the tab has no card', (tester) async {
    service = makeService(seedStore(InspectionStore(), trackerPage()));
    addTearDown(service.dispose);
    await pumpWithProviders(tester,
        service: service, child: const PrivacyView());
    await tester.pump();
    expect(find.text('Cookie banner'), findsNothing);
  });
}
