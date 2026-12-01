import 'package:flutter_test/flutter_test.dart';
import 'package:view_source_vibe/models/inspection/consent_run.dart';
import 'package:view_source_vibe/services/detection/consent_rules.dart';
import 'package:view_source_vibe/services/detection/engine.dart';

void main() {
  group('matchConsentButton', () {
    test('accepts exact phrases', () {
      expect(matchConsentButton('Tout accepter'), ConsentAction.accept);
      expect(matchConsentButton('  Alles weigeren '), ConsentAction.reject);
      expect(matchConsentButton('Accept all!'), ConsentAction.accept);
      expect(matchConsentButton('Reject\n  all →'), ConsentAction.reject);
    });

    test('rejects non-consent text', () {
      expect(matchConsentButton('Accept terms and create account'), isNull);
      expect(matchConsentButton('Accepteren en doorgaan naar betalen'), isNull);
      expect(matchConsentButton('Read more'), isNull);
    });
  });

  test('every consent rule has four non-empty expressions', () {
    final rules = consentRules.toList();
    expect(rules, isNotEmpty);
    for (final (entity, api) in rules) {
      expect(api.present, isNotEmpty, reason: entity.name);
      expect(api.isAnswered, isNotEmpty, reason: entity.name);
      expect(api.accept, isNotEmpty, reason: entity.name);
      expect(api.reject, isNotEmpty, reason: entity.name);
    }
  });

  test('tarteaucitron is detected from its script', () {
    final ds = detect(
      pageUrl: 'https://www.info.gouv.fr/',
      html: '<script src="/build/tarteaucitron.2777163b.js"></script>',
    );
    expect([for (final d in ds) d.name], contains('tarteaucitron'));
  });

  test('Consentmanager present check is specific, not just __cmp', () {
    final api =
        consentRules.firstWhere((r) => r.$1.name == 'Consentmanager').$2;
    expect(api.present, contains('userChoiceExists'));
  });

  test('tarteaucitron script pattern', () {
    List<String> run(String src) => [
          for (final d in detect(
              pageUrl: 'https://example.com/',
              html: '<script src="$src"></script>'))
            d.name
        ];
    expect(
        run('/tarteaucitron/tarteaucitron.min.js'), contains('tarteaucitron'));
    expect(run('/tarteaucitron/tarteaucitron.services.min.js'),
        contains('tarteaucitron'));
    expect(run('/build/tarteaucitron.2777163b.js'), contains('tarteaucitron'));
    expect(run('/js/mytarteaucitron.js'), isNot(contains('tarteaucitron')));
  });
}
