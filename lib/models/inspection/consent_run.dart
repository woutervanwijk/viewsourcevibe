import '../settings.dart';

/// Which moment of the consent run a set of observations belongs to.
enum ConsentPhase { before, afterReject, afterAccept }

enum ConsentAction { reject, accept }

/// How a choice was made: the CMP's own API or a click on its banner.
enum ConsentMethod { api, button }

/// [notNeeded]: a Leave alone probe, or no banner at all (the probe saw no
/// consent tool and no consent button, and the first action found nothing).
/// [notHandled]: a banner was seen but could not be answered, or the page
/// failed during the run.
enum ConsentOutcome { handled, partial, notHandled, notNeeded }

/// Unknown names (e.g. from a newer app version) give null, never throw.
T? _byName<T extends Enum>(List<T> values, Object? name) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return null;
}

class ConsentStep {
  final ConsentAction action;
  final ConsentMethod method;
  final bool confirmed;
  final DateTime at;

  const ConsentStep({
    required this.action,
    required this.method,
    required this.confirmed,
    required this.at,
  });

  Map<String, Object?> toJson() => {
        'action': action.name,
        'method': method.name,
        'confirmed': confirmed,
        'at': at.toIso8601String(),
      };

  /// Null when the step cannot be read (unknown action/method, bad date).
  static ConsentStep? fromJson(Map json) {
    final action = _byName(ConsentAction.values, json['action']);
    final method = _byName(ConsentMethod.values, json['method']);
    final at = DateTime.tryParse('${json['at']}');
    if (action == null || method == null || at == null) return null;
    return ConsentStep(
        action: action,
        method: method,
        confirmed: json['confirmed'] == true,
        at: at);
  }
}

/// What the page did in one phase: [requests] are the URLs first seen during
/// it, [cookies] the names present at its end.
class ConsentPhaseData {
  final List<String> requests;
  final List<String> cookies;

  const ConsentPhaseData({required this.requests, required this.cookies});

  Map<String, Object?> toJson() => {'requests': requests, 'cookies': cookies};

  static ConsentPhaseData fromJson(Map json) => ConsentPhaseData(
        requests: _strings(json['requests']),
        cookies: _strings(json['cookies']),
      );

  static List<String> _strings(Object? v) =>
      v is List ? [for (final e in v) '$e'] : const [];
}

class ConsentRun {
  final ConsentMode mode;
  final String? tool;
  final bool alreadyAnswered;
  final List<ConsentStep> steps;
  final Map<ConsentPhase, ConsentPhaseData> phases;
  final ConsentOutcome outcome;
  final String? note;

  const ConsentRun({
    required this.mode,
    this.tool,
    this.alreadyAnswered = false,
    this.steps = const [],
    this.phases = const {},
    required this.outcome,
    this.note,
  });

  /// A reject was made and the page confirmed it took effect.
  bool get rejectConfirmed =>
      steps.any((s) => s.action == ConsentAction.reject && s.confirmed);

  Map<String, Object?> toJson() => {
        'mode': mode.name,
        'tool': tool,
        'alreadyAnswered': alreadyAnswered,
        'steps': [for (final s in steps) s.toJson()],
        'phases': {for (final e in phases.entries) e.key.name: e.value.toJson()},
        'outcome': outcome.name,
        'note': note,
      };

  /// Unknown mode/outcome fall back to leaveAlone/notNeeded; unreadable steps
  /// and phases with unknown names are skipped.
  static ConsentRun fromJson(Map json) {
    final phases = <ConsentPhase, ConsentPhaseData>{};
    final rawPhases = json['phases'];
    if (rawPhases is Map) {
      for (final e in rawPhases.entries) {
        final phase = _byName(ConsentPhase.values, e.key);
        if (phase != null && e.value is Map) {
          phases[phase] = ConsentPhaseData.fromJson(e.value as Map);
        }
      }
    }
    final steps = <ConsentStep>[];
    final rawSteps = json['steps'];
    if (rawSteps is List) {
      for (final s in rawSteps) {
        final step = s is Map ? ConsentStep.fromJson(s) : null;
        if (step != null) steps.add(step);
      }
    }
    return ConsentRun(
      mode: _byName(ConsentMode.values, json['mode']) ?? ConsentMode.leaveAlone,
      tool: json['tool'] as String?,
      alreadyAnswered: json['alreadyAnswered'] == true,
      steps: steps,
      phases: phases,
      outcome: _byName(ConsentOutcome.values, json['outcome']) ??
          ConsentOutcome.notNeeded,
      note: json['note'] as String?,
    );
  }
}
