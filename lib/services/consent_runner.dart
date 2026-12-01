import '../models/inspection/consent_run.dart';
import '../models/settings.dart';

/// The page's resource URLs and its document's `performance.timeOrigin`
/// (null when unknown): a new time origin means the document was reloaded.
typedef PageResources = ({List<String> urls, double? timeOrigin});

/// What the runner needs from the page. Implemented over the WebView.
/// [consent] ops: 'probe' | 'accept' | 'reject' | 'check'; the result is
/// `{tool, method: 'api'|'button'|null, present, answered, ok}`.
abstract interface class ConsentPage {
  Future<Map<String, dynamic>?> consent(String op);
  Future<PageResources> resources();
  Future<List<String>> cookieNames();
  Future<void> waitQuiet(Duration cap);
  Uri? get currentUrl;
}

/// Drives the before / after-reject / after-accept phases of a consent run.
/// Never throws: page errors become a `notHandled` run.
class ConsentRunner {
  final ConsentPage page;
  final Duration phaseWait;
  final DateTime Function() _clock;

  ConsentRunner(this.page,
      {this.phaseWait = const Duration(seconds: 5), DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  Future<ConsentRun> run(ConsentMode mode, Uri pageUrl) async {
    final phases = <ConsentPhase, ConsentPhaseData>{};
    final steps = <ConsentStep>[];
    final notes = <String>[];
    String? tool;
    var alreadyAnswered = false;

    ConsentRun finish(ConsentOutcome outcome, [String? note]) {
      final all = [...notes, if (note != null) note];
      return ConsentRun(
        mode: mode,
        tool: tool,
        alreadyAnswered: alreadyAnswered,
        steps: steps,
        phases: phases,
        outcome: outcome,
        note: all.isEmpty ? null : all.join('; '),
      );
    }

    try {
      final probe = await page.consent('probe');
      tool = _string(probe, 'tool');
      final probePresent = _flag(probe, 'present');
      final probeSawBanner = _string(probe, 'method') != null;
      alreadyAnswered = probePresent && _flag(probe, 'answered');

      final before = await page.resources();
      final seen = <String>{...before.urls};
      var prev = before;
      final baseline = page.currentUrl ?? pageUrl;
      phases[ConsentPhase.before] = ConsentPhaseData(
          requests: before.urls, cookies: await page.cookieNames());

      if (mode == ConsentMode.leaveAlone) {
        return finish(ConsentOutcome.notNeeded);
      }

      final actions = switch (mode) {
        ConsentMode.acceptAll => [ConsentAction.accept],
        ConsentMode.rejectAll => [ConsentAction.reject],
        _ => [ConsentAction.reject, ConsentAction.accept],
      };

      for (final action in actions) {
        final first = action == actions.first;
        if (_navigatedAway(baseline, page.currentUrl)) {
          return finish(ConsentOutcome.partial, 'site navigated away');
        }
        final result = await page.consent(action.name);
        if (!_flag(result, 'ok')) {
          if (!first) {
            return finish(
                ConsentOutcome.partial, '${action.name} not possible');
          }
          // Nothing seen by the probe and nothing to click: no banner.
          return probeSawBanner
              ? finish(ConsentOutcome.notHandled)
              : finish(ConsentOutcome.notNeeded, 'no cookie banner found');
        }
        final method = _string(result, 'method') == 'api'
            ? ConsentMethod.api
            : ConsentMethod.button;
        // Recorded now so a later error keeps it; confirmed after the check.
        final step = ConsentStep(
            action: action, method: method, confirmed: false, at: _clock());
        steps.add(step);
        await page.waitQuiet(phaseWait);

        if (_navigatedAway(baseline, page.currentUrl)) {
          return finish(ConsentOutcome.partial, 'site navigated away');
        }

        final check = await page.consent('check');
        // An API that already reported "answered" before we acted cannot
        // show that our reject took effect.
        final unverifiable = alreadyAnswered &&
            method == ConsentMethod.api &&
            action == ConsentAction.reject;
        if (unverifiable) {
          notes.add('consent existed before; reject not verifiable');
        }
        steps[steps.length - 1] = ConsentStep(
          action: action,
          method: method,
          confirmed:
              !unverifiable && _flag(check, 'answered') && _flag(check, 'ok'),
          at: step.at,
        );

        final now = await page.resources();
        final urls = now.urls;
        final reloaded = prev.timeOrigin != null && now.timeOrigin != null
            ? prev.timeOrigin != now.timeOrigin
            : prev.urls.isNotEmpty && !urls.contains(prev.urls.first);
        final fresh = [
          for (final u in urls)
            if (reloaded || !seen.contains(u)) u
        ];
        seen.addAll(urls);
        prev = now;
        phases[action == ConsentAction.reject
                ? ConsentPhase.afterReject
                : ConsentPhase.afterAccept] =
            ConsentPhaseData(
                requests: fresh, cookies: await page.cookieNames());

        if (action == ConsentAction.reject &&
            actions.length > 1 &&
            method == ConsentMethod.button &&
            !probePresent) {
          return finish(ConsentOutcome.partial, 'accept not possible (no API)');
        }
      }
      return finish(ConsentOutcome.handled);
    } catch (e) {
      return finish(ConsentOutcome.notHandled, e.toString());
    }
  }

  static bool _flag(Map<String, dynamic>? m, String key) => m?[key] == true;

  static String? _string(Map<String, dynamic>? m, String key) {
    final v = m?[key];
    return v is String ? v : null;
  }

  static bool _navigatedAway(Uri start, Uri? now) =>
      now != null && now.removeFragment() != start.removeFragment();
}
