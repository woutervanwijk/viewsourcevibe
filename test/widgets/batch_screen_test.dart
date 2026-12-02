import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:view_source_vibe/screens/batch_screen.dart';
import 'package:view_source_vibe/models/settings.dart';
import 'package:view_source_vibe/services/batch_runner.dart';

import '../support/fake_batch_target.dart';

Future<BatchRunner> pumpBatchScreen(WidgetTester tester,
    {Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final runner = BatchRunner(FakeBatchTarget());
  await tester.pumpWidget(ChangeNotifierProvider<BatchRunner>.value(
      value: runner, child: const MaterialApp(home: BatchScreen())));
  await tester.pumpAndSettle();
  return runner;
}

void main() {
  testWidgets('the site count follows the text', (tester) async {
    await pumpBatchScreen(tester);
    await tester.enterText(
        find.byType(TextField), 'kvk.nl\njavascript:x\nexample.com');
    await tester.pump();
    expect(find.text('2 site(s)'), findsOneWidget);
    expect(find.text('1 line(s) skipped: javascript:x'), findsOneWidget);
  });

  testWidgets('Start is disabled without sites', (tester) async {
    await pumpBatchScreen(tester);
    expect(find.text('One site per line'), findsOneWidget);
    ButtonStyleButton start() =>
        tester.widget(find.widgetWithText(FilledButton, 'Start'));
    expect(start().onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'kvk.nl');
    await tester.pump();
    expect(start().onPressed, isNotNull);
  });

  testWidgets('the list is restored and saved', (tester) async {
    await pumpBatchScreen(tester, prefs: {'batch_urls': 'kvk.nl\nexample.com'});
    expect(find.text('2 site(s)'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'a.nl');
    await tester.pump();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('batch_urls'), 'a.nl');
  });

  testWidgets('both switches show their default', (tester) async {
    await pumpBatchScreen(tester);
    expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(
                SwitchListTile, 'Clear site data before each site'))
            .value,
        isTrue);
    expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(
                SwitchListTile, 'Also measure a fresh load (slower)'))
            .value,
        isFalse);
  });

  testWidgets('Cookie banners defaults to Compare and passes the choice',
      (tester) async {
    final target = FakeBatchTarget();
    SharedPreferences.setMockInitialValues({'batch_urls': 'kvk.nl'});
    final tmp = Directory.systemTemp.createTempSync('batch_screen_test');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final runner = BatchRunner(target,
        poll: const Duration(milliseconds: 1),
        settle: Duration.zero,
        lateWait: Duration.zero,
        workDir: () async => tmp);
    await tester.pumpWidget(ChangeNotifierProvider<BatchRunner>.value(
        value: runner,
        child: MaterialApp(
            home: Builder(
                builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const BatchScreen())),
                    child: const Text('open'))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Cookie banners'), findsOneWidget);
    expect(find.text('Compare (reject, then accept)'), findsOneWidget);
    await tester.tap(find.text('Compare (reject, then accept)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accept all').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Start'));
    for (var i = 0; i < 100 && target.consentModes.isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(target.consentModes, [ConsentMode.acceptAll]);
    runner.cancel();
    await tester.pump(const Duration(seconds: 6));
  });
}
