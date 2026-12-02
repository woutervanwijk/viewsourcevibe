import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:view_source_vibe/services/collectors/vsv_consent_js.dart';
import 'package:view_source_vibe/services/detection/consent_rules.dart';

void main() {
  test('script embeds every rule and the phrase lists', () {
    final js = buildConsentScript();
    expect(js, contains('window.__vsv_consent'));
    for (final (entity, api) in consentRules) {
      expect(js, contains(api.accept));
      expect(js, contains(api.reject));
      expect(js, contains(api.present));
      expect(js, contains(api.isAnswered));
      expect(js, contains(jsonEncode(entity.name)));
    }
    expect(js, contains(jsonEncode(consentAcceptPhrases)));
    expect(js, contains(jsonEncode(consentRejectPhrases)));
  });

  test('a fixed or sticky container must be about consent', () {
    final js = buildConsentScript();
    expect(js, contains(jsonEncode(consentContainerWords)));
    expect(consentContainerWords, containsAll(['cookie', 'consent', 'gdpr']));
    expect(js, contains('hasConsentWord('));
  });

  test('a button container confirms only on a visible to gone change', () {
    final js = buildConsentScript();
    expect(js, contains('wasVisible: !containerGone(b.container)'));
    expect(js, contains('last.wasVisible && containerGone(last.container)'));
  });

  test('an element with no width or no height is not visible', () {
    expect(buildConsentScript(),
        contains('if (!r || r.width === 0 || r.height === 0) return false;'));
  });

  test('consentCall wraps the op', () {
    expect(consentCall('reject'),
        'window.__vsv_consent && window.__vsv_consent("reject")');
  });

  test('script has no print or console.log', () {
    final js = buildConsentScript();
    expect(js, isNot(contains('print(')));
    expect(js, isNot(contains('console.log')));
  });
}
