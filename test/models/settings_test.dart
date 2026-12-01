import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:view_source_vibe/models/settings.dart';

void main() {
  group('AppSettings browser behavior options', () {
    test('cache disabled and cookie cleaning are off by default; '
        'scroll page once is on', () {
      final s = AppSettings();
      expect(s.disableBrowserCache, isFalse);
      expect(s.cleanCookies, isFalse);
      expect(s.scrollThroughPage, isTrue);
    });

    test('setters toggle and notify', () {
      final s = AppSettings();
      var notified = 0;
      s.addListener(() => notified++);
      s.disableBrowserCache = true;
      s.cleanCookies = true;
      expect(s.disableBrowserCache, isTrue);
      expect(s.cleanCookies, isTrue);
      expect(notified, 2);
      // same value: no notify
      s.disableBrowserCache = true;
      expect(notified, 2);
      s.resetToDefaults();
      expect(s.disableBrowserCache, isFalse);
      expect(s.cleanCookies, isFalse);
      expect(s.scrollThroughPage, isTrue);
    });
  });

  group('AppSettings consentMode', () {
    test('consentMode defaults to leaveAlone', () {
      expect(AppSettings().consentMode, ConsentMode.leaveAlone);
    });

    test('consentMode persists', () async {
      SharedPreferences.setMockInitialValues({});
      final s = AppSettings();
      await s.initialize();
      s.consentMode = ConsentMode.compare;
      await Future<void>.delayed(Duration.zero);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('consentMode'), 'compare');
      final reloaded = AppSettings();
      await reloaded.initialize();
      expect(reloaded.consentMode, ConsentMode.compare);
      reloaded.resetToDefaults();
      expect(reloaded.consentMode, ConsentMode.leaveAlone);
    });

    test('unknown stored consentMode falls back to leaveAlone', () async {
      SharedPreferences.setMockInitialValues({'consentMode': 'bogus'});
      final s = AppSettings();
      await s.initialize();
      expect(s.consentMode, ConsentMode.leaveAlone);
    });
  });
}
