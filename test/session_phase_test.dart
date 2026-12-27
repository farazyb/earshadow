// Intent (the approved plan): "The engine publishes its phase (meaning,
// listen, your turn, checking, score, you said, paused)", the result screen
// gives what the session added up to, and a line about voice control must not
// be spoken into a recording.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';

import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

class _Rig {
  _Rig([List<Object>? marks]) {
    engine = SessionEngine(
      pack: threeSentencePack(),
      player: FakePlayer(),
      speaker: speaker,
      store: MemoryStore(),
      scoring: marks == null
          ? null
          : Scoring(
              recorder: recorder,
              scorer: ScriptedScorer(marks),
              mastery: MemoryMastery(),
            ),
    );
    engine.states.listen((s) {
      final step = s.result == null
          ? s.phase.name
          : '${s.phase.name} ${s.result!.score} of ${s.result!.index}';
      if (steps.isEmpty || steps.last != step) steps.add(step);
    });
  }

  final speaker = FakeSpeaker();
  final recorder = FakeRecorder();
  late final SessionEngine engine;
  final steps = <String>[];
}

/// A miss naming the word the model found least clear.
const _unclearStation = AttemptScore(
  vocabulary: 70,
  pronunciation: 48,
  fluency: 68,
  weakestWord: 'station',
);

void main() {
  test('without scoring it alternates listening and the learner\'s turn', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      // Cue, clip, the 8 s turn, and into the second play.
      async.elapse(const Duration(seconds: 14));
      r.engine.pause();
      async.elapse(const Duration(seconds: 1));

      expect(r.steps, ['listen', 'yourTurn', 'listen', 'paused']);
    });
  });

  test('a miss and then a pass go through checking to the score', () {
    fakeAsync((async) {
      final r = _Rig([_unclearStation, goodAttempt]);
      r.engine.start();
      // Long enough for a miss, then a pass and the start of the next one.
      async.elapse(const Duration(seconds: 26));

      expect(r.steps.take(11), [
        'listen',
        'yourTurn',
        'checking',
        'score 62 of 0',
        'youSaid',
        'listen',
        'yourTurn',
        'checking',
        'score 85 of 0',
        'listen',
        'yourTurn',
      ]);
      final summary = r.engine.summary;
      expect(summary.passed, 1);
      expect(summary.hardestWord, 'station');
      expect(summary.skipped, 0);
    });
  });

  test('the summary counts what was heard and what was skipped', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 6));
      r.engine.skip();
      async.elapse(const Duration(seconds: 6));

      expect(r.engine.summary.practised, 2);
      expect(r.engine.summary.skipped, 1);
      expect(r.engine.summary.scored, isFalse);
    });
  });

  test('an announced line waits for the take to end', () {
    fakeAsync((async) {
      final r = _Rig([weakAttempt]);
      r.engine.start();
      // The cue takes 2 s and the clip 3 s, so the take is running at 6 s.
      async.elapse(const Duration(seconds: 6));
      expect(r.recorder.recording, isTrue);

      r.engine.announce('Voice commands are off.');
      expect(r.speaker.spoken, isNot(contains('Voice commands are off.')));
      async.elapse(const Duration(seconds: 7));

      expect(r.speaker.spoken, contains('Voice commands are off.'));
      expect(r.recorder.cancelled, 0);
    });
  });
}
