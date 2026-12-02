import 'package:flutter_test/flutter_test.dart';
import 'package:view_source_vibe/models/inspection/consent_run.dart';
import 'package:view_source_vibe/models/settings.dart';

ConsentStep _step({bool confirmed = true, ConsentAction? action}) =>
    ConsentStep(
        action: action ?? ConsentAction.reject,
        method: ConsentMethod.api,
        confirmed: confirmed,
        at: DateTime.utc(2026, 12, 1, 10, 30));

void main() {
  test('ConsentRun json round trip', () {
    final run = ConsentRun(
      mode: ConsentMode.compare,
      tool: 'Didomi',
      alreadyAnswered: true,
      steps: [_step(), _step(action: ConsentAction.accept, confirmed: false)],
      phases: const {
        ConsentPhase.before: ConsentPhaseData(
            requests: ['https://a.test/x'], cookies: ['_ga']),
        ConsentPhase.afterReject:
            ConsentPhaseData(requests: [], cookies: ['euconsent']),
        ConsentPhase.afterAccept: ConsentPhaseData(
            requests: ['https://t.test/p', 'https://u.test/q'],
            cookies: ['_ga', '_fbp']),
      },
      outcome: ConsentOutcome.partial,
      note: 'second step not confirmed',
    );
    final back = ConsentRun.fromJson(run.toJson());
    expect(back.mode, ConsentMode.compare);
    expect(back.tool, 'Didomi');
    expect(back.alreadyAnswered, isTrue);
    expect(back.outcome, ConsentOutcome.partial);
    expect(back.note, 'second step not confirmed');
    expect(back.steps.length, 2);
    expect(back.steps[0].at, DateTime.utc(2026, 12, 1, 10, 30));
    expect(back.steps[1].action, ConsentAction.accept);
    expect(back.steps[1].confirmed, isFalse);
    expect(back.steps[0].method, ConsentMethod.api);
    expect(back.phases.keys, run.phases.keys);
    expect(back.phases[ConsentPhase.afterAccept]!.requests,
        ['https://t.test/p', 'https://u.test/q']);
    expect(back.phases[ConsentPhase.afterReject]!.cookies, ['euconsent']);
  });

  test('fromJson tolerates unknown enum names', () {
    final back = ConsentRun.fromJson({
      'mode': 'nope',
      'outcome': 'nope',
      'steps': [
        {'action': 'nope', 'method': 'api', 'confirmed': true, 'at': 'x'}
      ],
      'phases': {
        'nope': {'requests': [], 'cookies': []},
        'before': {'requests': ['a'], 'cookies': []},
      },
    });
    expect(back.mode, ConsentMode.leaveAlone);
    expect(back.outcome, ConsentOutcome.notNeeded);
    expect(back.steps, isEmpty);
    expect(back.phases.keys, [ConsentPhase.before]);
  });

  test('rejectConfirmed is false for an unconfirmed reject', () {
    ConsentRun run(List<ConsentStep> steps) => ConsentRun(
        mode: ConsentMode.rejectAll,
        steps: steps,
        outcome: ConsentOutcome.handled);
    expect(run([_step(confirmed: false)]).rejectConfirmed, isFalse);
    expect(run([_step(confirmed: true)]).rejectConfirmed, isTrue);
    expect(
        run([_step(confirmed: true, action: ConsentAction.accept)])
            .rejectConfirmed,
        isFalse);
  });
}
