import '../../models/inspection/consent_run.dart';
import 'catalog.dart';

/// JS expressions, each evaluated in the page world, that drive a consent
/// tool's own public API. [present] and [isAnswered] are truthy/falsy;
/// [accept] and [reject] perform the action.
class ConsentApi {
  final String present;
  final String isAnswered;
  final String accept;
  final String reject;

  const ConsentApi({
    required this.present,
    required this.isAnswered,
    required this.accept,
    required this.reject,
  });
}

/// Words (lower-case) that make a fixed or sticky element a consent dialog
/// when they appear in its id, class or text; elements whose id or class
/// names a consent tool are tried first.
const consentContainerWords = <String>[
  'cookie',
  'cookies',
  'consent',
  'privacy',
  'tracking',
  'gdpr',
  'rgpd',
  'données',
  'datenschutz',
  'toestemming',
  'cookiebeleid',
  'privacidad',
  'riservatezza',
];

/// Button labels that mean "accept everything" (lower-case, normalised).
const consentAcceptPhrases = <String>[
  'accept all',
  'accept',
  'agree',
  'allow all',
  'tout accepter',
  'accepter',
  'alles accepteren',
  'accepteren',
  'akkoord',
  'alle akzeptieren',
  'akzeptieren',
  'aceptar todo',
  'accetta tutto',
];

/// Button labels that mean "refuse everything" (lower-case, normalised).
const consentRejectPhrases = <String>[
  'reject all',
  'decline',
  'refuse',
  'tout refuser',
  'continuer sans accepter',
  'alles weigeren',
  'weigeren',
  'alle ablehnen',
  'ablehnen',
  'rechazar todo',
  'rifiuta tutto',
];

/// Classifies a button label as accept/reject, or null when it is neither.
/// Exact match only, so "Accept terms and create account" never counts.
ConsentAction? matchConsentButton(String text) {
  final t = text
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'[\s.!→]+$'), '')
      .trim();
  if (consentAcceptPhrases.contains(t)) return ConsentAction.accept;
  if (consentRejectPhrases.contains(t)) return ConsentAction.reject;
  return null;
}

/// Catalogue entities that have a consent API, in catalogue order.
Iterable<(Entity, ConsentApi)> get consentRules sync* {
  for (final e in catalog) {
    final api = e.consent;
    if (api != null) yield (e, api);
  }
}
