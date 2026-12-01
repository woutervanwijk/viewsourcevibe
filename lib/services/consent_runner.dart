import '../models/inspection/consent_run.dart';
import '../models/settings.dart';

/// What the runner needs from the page. Implemented over the WebView.
/// [consent] ops: 'probe' | 'accept' | 'reject' | 'check'; the result is
/// `{tool, method: 'api'|'button'|null, present, answered, ok}`.
abstract interface class ConsentPage {
  Future<Map<String, dynamic>?> consent(String op);
  Future<List<String>> resourceUrls();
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
    String? tool;
    var alreadyAnswered = false;

    ConsentRun finish(ConsentOutcome outcome, [String? note]) => ConsentRun(
          mode: mode,
          tool: tool,
          alreadyAnswered: alreadyAnswered,
          steps: steps,
          phases: phases,
          outcome: outcome,
          note: note,
        );

    try {
      final probe = await page.consent('probe');
      tool = _string(probe, 'tool');
      final probePresent = _flag(probe, 'present');
      alreadyAnswered = probePresent && _flag(probe, 'answered');

      final beforeUrls = await page.resourceUrls();
      final seen = <String>{...beforeUrls};
      var prevUrls = beforeUrls;
      final baseline = page.currentUrl ?? pageUrl;
      phases[ConsentPhase.before] = ConsentPhaseData(
          requests: beforeUrls, cookies: await page.cookieNames());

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
        final result = await page.consent(action.name);
        if (!_flag(result, 'ok')) {
          return first
              ? finish(ConsentOutcome.notHandled)
              : finish(ConsentOutcome.partial, '${action.name} not possible');
        }
        final method = _string(result, 'method') == 'api'
            ? ConsentMethod.api
            : ConsentMethod.button;
        await page.waitQuiet(phaseWait);

        if (_navigatedAway(baseline, page.currentUrl)) {
          steps.add(ConsentStep(
              action: action, method: method, confirmed: false, at: _clock()));
          return finish(ConsentOutcome.partial, 'site navigated away');
        }

        final check = await page.consent('check');
        steps.add(ConsentStep(
          action: action,
          method: method,
          confirmed: _flag(check, 'answered') && _flag(check, 'ok'),
          at: _clock(),
        ));

        final urls = await page.resourceUrls();
        final reloaded = prevUrls.isNotEmpty && !urls.contains(prevUrls.first);
        final fresh = [
          for (final u in urls)
            if (reloaded || !seen.contains(u)) u
        ];
        seen.addAll(urls);
        prevUrls = urls;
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
