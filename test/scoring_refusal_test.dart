// Intent: a bug. Every failed score was spoken as "Could not score that
// attempt.", so with the screen off a refused model, key or credit sounded like
// a lost connection, nothing said it would never work, and the sentence stayed
// locked. The learner must hear the cause and what to do, and the session log
// must keep the status.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';

import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

class _Rig {
  _Rig(List<Object> outcomes, {Duration answers = Duration.zero})
      : scorer = ScriptedScorer(outcomes, delay: answers) {
    engine = SessionEngine(
      pack: threeSentencePack(),
      player: player,
      speaker: speaker,
      store: MemoryStore(),
      scoring: Scoring(
        recorder: recorder,
        scorer: scorer,
        mastery: mastery,
      ),
      log: log.add,
    );
  }

  final player = FakePlayer();
  final speaker = FakeSpeaker();
  final recorder = FakeRecorder();
  final mastery = MemoryMastery();
  final log = <String>[];
  final ScriptedScorer scorer;
  late final SessionEngine engine;

  /// The lines that say why an attempt got no score.
  List<String> get refusals =>
      speaker.spoken.where((line) => line.contains('OpenRouter')).toList();
}

// 2 s start cue, 3 s clip, 3.8 s of recording, then the answer.
const _firstAnswer = Duration(seconds: 9);

const _keyRefused =
    ScoringFailure(ScoringProblem.keyRefused, 'OpenRouter answered 401');
const _noCredit =
    ScoringFailure(ScoringProblem.noCredit, 'OpenRouter answered 402');
const _modelRefused =
    ScoringFailure(ScoringProblem.modelRefused, 'OpenRouter answered 404');
const _offline = ScoringFailure(
  ScoringProblem.unreachable,
  'request failed: SocketException',
);
const _busy = ScoringFailure(ScoringProblem.busy, 'OpenRouter answered 503');

void main() {
  for (final (failure, cause, action) in [
    (_keyRefused, 'refused your key', 'enter it in Settings'),
    (_noCredit, 'credit or spending limit has run out', 'Add credit'),
    (_modelRefused, 'would not run the scoring model', 'need an update'),
  ]) {
    test('${failure.problem.name} is named once with what to do, and the loop '
        'goes on unmarked', () {
      fakeAsync((async) {
        final r = _Rig([failure]);
        r.engine.start();
        async.elapse(_firstAnswer);
        async.elapse(const Duration(seconds: 30));

        expect(r.refusals, hasLength(1));
        expect(r.refusals.single, contains(cause));
        expect(r.refusals.single, contains('scoring is off'));
        expect(r.refusals.single, contains(action));
        expect(r.engine.state.scoringOff, r.refusals.single);
        expect(r.scorer.scored, ['s1']);
        expect(r.recorder.recording, isFalse);
        expect(r.recorder.linkUp, isFalse);
        expect(r.player.plays.length, greaterThan(3));

        r.engine.next();
        async.elapse(const Duration(seconds: 1));
        expect(r.engine.index, 1);
        expect(r.mastery.saved, isEmpty);
      });
    });
  }

  for (final (failure, cause, action) in [
    (_offline, 'No connection', 'Check your internet'),
    (_busy, 'busy', 'Try again'),
  ]) {
    test('${failure.problem.name} leaves scoring on, so the next attempt '
        'can pass', () {
      fakeAsync((async) {
        final r = _Rig([failure, goodAttempt]);
        r.engine.start();
        async.elapse(_firstAnswer);

        expect(r.refusals.single, contains(cause));
        expect(r.refusals.single, contains(action));
        expect(r.engine.index, 0);
        expect(r.engine.state.scoringOff, isNull);

        async.elapse(const Duration(seconds: 12));
        expect(r.mastery.saved['three'], {'s1': Mastery.mastered});
      });
    });
  }

  test('a refusal cut off by a command is said again', () {
    fakeAsync((async) {
      final r = _Rig([_noCredit]);
      r.engine.start();
      async.elapse(_firstAnswer);
      expect(r.refusals, hasLength(1));

      // The refusal takes two seconds to say.
      r.engine.repeat();
      async.elapse(const Duration(seconds: 10));

      expect(r.refusals, hasLength(2));
      expect(r.refusals.last, r.refusals.first);
    });
  });

  test('a refusal that arrives after the learner has moved on still turns '
      'scoring off', () {
    fakeAsync((async) {
      final r = _Rig([_keyRefused], answers: const Duration(seconds: 5));
      r.engine.start();
      async.elapse(_firstAnswer);
      r.engine.pause();
      async.elapse(const Duration(seconds: 10));

      expect(r.engine.state.playing, isFalse);
      expect(r.engine.state.scoringOff, contains('refused your key'));
      expect(r.refusals, isEmpty);

      r.engine.resume();
      async.elapse(const Duration(seconds: 30));
      expect(r.refusals, hasLength(1));
      expect(r.scorer.scored, ['s1']);
    });
  });

  test('sentences passed before a refusal still count in the result', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt, _noCredit]);
      r.engine.start();
      async.elapse(const Duration(seconds: 30));

      expect(r.engine.state.scoringOff, isNotNull);
      expect(r.engine.summary.scored, isTrue);
      expect(r.engine.summary.passed, 1);
    });
  });

  test('the session log keeps what was refused and the status', () {
    fakeAsync((async) {
      final r = _Rig([_modelRefused]);
      r.engine.start();
      async.elapse(_firstAnswer);

      expect(
        r.log,
        contains('score failed: modelRefused, OpenRouter answered 404'),
      );
    });
  });
}
