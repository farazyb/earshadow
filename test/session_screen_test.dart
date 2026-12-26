// Intent (the approved plan): the Session screen shows the engine's phase as
// one word with the sentence, Back, Repeat, Pause, Next and an always visible
// Stop; the state word is never a live region, so TalkBack cannot speak into a
// recording; the back gesture does not end a session.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';

import 'support/shell.dart';

Future<Shell> _running(WidgetTester tester) async {
  final s = Shell()
    ..session.voiceProblem = 'Voice commands are off: no model.';
  await s.pump(tester);
  await tester.tap(find.text('Start practice'));
  await tester.pump();
  await tester.tap(find.text('Start now'));
  await tester.pumpAndSettle();
  return s;
}

SessionState _state(
  SessionPhase phase, {
  int index = 0,
  AttemptResult? result,
}) => SessionState(
  index: index,
  playing: phase != SessionPhase.paused,
  loops: 0,
  phase: phase,
  result: result,
);

void main() {
  testWidgets('shows each phase as a word that TalkBack is not told to read', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final s = await _running(tester);

    for (final (phase, word) in [
      (SessionPhase.listen, 'Listen'),
      (SessionPhase.yourTurn, 'Your turn'),
      (SessionPhase.checking, 'Checking'),
      (SessionPhase.paused, 'Paused'),
    ]) {
      s.session.report(_state(phase));
      await tester.pump();
      expect(find.text(word), findsOneWidget);
      expect(find.text('Sentence number 1.'), findsOneWidget);
      expect(
        find.semantics.byPredicate(
          (node) => node.flagsCollection.isLiveRegion,
          describeMatch: (_) => 'live region',
        ),
        findsNothing,
      );
    }
    semantics.dispose();
  });

  testWidgets('keeps showing why scoring was turned off', (tester) async {
    final s = await _running(tester);
    final why = scoringProblemPrompt(ScoringProblem.keyRefused);

    s.session.report(
      SessionState(
        index: 0,
        playing: true,
        loops: 1,
        phase: SessionPhase.listen,
        scoringOff: why,
      ),
    );
    await tester.pump();

    expect(find.text(why), findsOneWidget);
  });

  testWidgets('a score stays with the sentence it marked', (tester) async {
    final s = await _running(tester);

    s.session.report(
      _state(
        SessionPhase.score,
        index: 1,
        result: const AttemptResult(index: 0, score: 85, passed: true),
      ),
    );
    await tester.pump();

    expect(find.text('85'), findsOneWidget);
    expect(find.text('Passed'), findsOneWidget);
    expect(find.text('Sentence number 1.'), findsOneWidget);
  });

  testWidgets('its buttons drive the session and Stop ends it at once', (
    tester,
  ) async {
    final s = await _running(tester);
    s.session.report(_state(SessionPhase.listen));
    await tester.pump();

    for (final label in ['Back', 'Repeat', 'Pause', 'Next']) {
      await tester.tap(find.text(label));
    }
    s.session.report(_state(SessionPhase.paused));
    await tester.pump();
    await tester.tap(find.text('Resume'));
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();

    expect(s.session.calls, [
      'back',
      'repeat',
      'pause',
      'next',
      'resume',
      'stop',
    ]);
    expect(find.text('Session done'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('the back gesture leaves the app without ending the session', (
    tester,
  ) async {
    final s = await _running(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(s.movedToBack, 1);
    expect(s.session.calls, isEmpty);
    expect(find.text('Stop'), findsOneWidget);
  });
}
