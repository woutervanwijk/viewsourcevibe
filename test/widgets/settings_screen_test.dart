import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:view_source_vibe/models/settings.dart';
import 'package:view_source_vibe/screens/settings_screen.dart';

void main() {
  testWidgets('the wide cookie banner dropdown leaves the text its width',
      (tester) async {
    SharedPreferences.setMockInitialValues({'consentMode': 'compare'});
    tester.view.physicalSize = const Size(600, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = AppSettings();
    await settings.initialize();
    await tester.pumpWidget(ChangeNotifierProvider<AppSettings>.value(
        value: settings, child: const MaterialApp(home: SettingsScreen())));
    await tester.pump();

    expect(tester.getSize(find.text('Cookie banners')).width, greaterThan(90));
    expect(tester.getSize(find.textContaining('Answer cookie banners')).width,
        greaterThan(300));
  });
}
