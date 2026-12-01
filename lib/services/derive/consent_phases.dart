import '../../models/inspection/consent_run.dart';
import '../../models/inspection/observed.dart';
import '../../models/inspection/page_inspection.dart';
import '../../utils/cookie_utils.dart';
import '../detection/engine.dart';
import 'cookies.dart';
import 'detections.dart';

/// A tracker seen in at least one consent phase.
class PhasedTracker {
  final Detection detection;
  final ConsentPhase firstPhase;
  final Set<ConsentPhase> activeIn;

  const PhasedTracker({
    required this.detection,
    required this.firstPhase,
    required this.activeIn,
  });

  String get name => detection.name;

  /// Active after the reject although it was already there before the choice.
  bool get continuedAfterReject =>
      activeIn.contains(ConsentPhase.afterReject) &&
      firstPhase == ConsentPhase.before;
}

/// Which trackers were active before the choice, after a refusal and after
/// acceptance, from what the consent run recorded.
class ConsentPhasesView {
  final ConsentRun run;

  /// Sorted by first phase, then name.
  final List<PhasedTracker> trackers;

  const ConsentPhasesView({required this.run, required this.trackers});

  /// The run did something (clicked or called the CMP).
  bool get hasSteps => run.steps.isNotEmpty;

  /// The Privacy tab shows the consent card.
  bool get showsCard => hasSteps || run.alreadyAnswered || run.tool != null;

  /// Trackers whose first appearance was in [p].
  List<PhasedTracker> inPhase(ConsentPhase p) => [
        for (final t in trackers)
          if (t.firstPhase == p) t
      ];

  /// Names of every tracker active in [p], sorted, without duplicates.
  List<String> namesActiveIn(ConsentPhase p) => ({
        for (final t in trackers)
          if (t.activeIn.contains(p)) t.name
      }.toList()
        ..sort());

  /// Trackers still active after a refusal the page confirmed.
  List<String> get despiteReject =>
      run.rejectConfirmed ? namesActiveIn(ConsentPhase.afterReject) : const [];
}

/// Null when the inspection has no consent run.
ConsentPhasesView? deriveConsentPhases(PageInspection p) {
  final consent = p.consent;
  if (consent is! Present<ConsentRun>) return null;
  final run = consent.value;

  var pageUrl = detectionTextsOf(p).pageUrl;
  if (pageUrl.isEmpty) {
    final target = p.target;
    if (target is UrlTarget) pageUrl = target.url.toString();
  }

  final byName = <String, ({Detection detection, Set<ConsentPhase> active})>{};
  for (final phase in ConsentPhase.values) {
    final data = run.phases[phase];
    if (data == null) continue;
    final found = detect(
      pageUrl: pageUrl,
      source: const [],
      requests: data.requests,
      cookies: [
        for (final name in data.cookies.toSet())
          cookieInfoToMap(CookieUtils.analyze('$name=', 'Browser')),
      ],
    );
    for (final d in found) {
      if (!d.category.isTracking) continue;
      if (d.requests == 0 && d.cookies.isEmpty) continue;
      byName
          .putIfAbsent(d.name, () => (detection: d, active: <ConsentPhase>{}))
          .active
          .add(phase);
    }
  }

  final trackers = [
    for (final e in byName.values)
      PhasedTracker(
        detection: e.detection,
        firstPhase: ConsentPhase.values.firstWhere(e.active.contains),
        activeIn: e.active,
      ),
  ]..sort((a, b) {
      final byPhase = a.firstPhase.index.compareTo(b.firstPhase.index);
      return byPhase != 0 ? byPhase : a.name.compareTo(b.name);
    });
  return ConsentPhasesView(run: run, trackers: trackers);
}
