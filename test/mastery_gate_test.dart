// Intents: the ask for "shadowing scores and the mastery gate", with its gate
// choice "soft: after passing, or by a confirmed skip marked not yet mastered"
// and spec 4.1 "only when the system detects a defined proficiency threshold
// does the application unlock the subsequent chunk".
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';

import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

class _Rig {
  _Rig(
    List<Object> outcomes, {
    bool brokenMic = false,
    bool unreadable = false,
    Duration micOpens = Duration.zero,
    Duration micReleases = Duration.zero,
    Duration saves = Duration.zero,
    bool silent = false,
    int pass = 70,
  })  : scorer = ScriptedScorer(outcomes),
        store = MemoryStore(saveDelay: saves),
        recorder = FakeRecorder(
          broken: brokenMic,
          unreadable: unreadable,
          openDelay: micOpens,
          cancelDelay: micReleases,
          silent: silent,
        ) {
    engine = SessionEngine(
      pack: threeSentencePack(),
      player: player,
      speaker: speaker,
      store: store,
      scoring: Scoring(
        recorder: recorder,
        scorer: scorer,
        mastery: mastery,
        passScore: pass,
      ),
    );
  }

  final player = FakePlayer();
  final speaker = FakeSpeaker();
  final MemoryStore store;
  final mastery = MemoryMastery();
  final ScriptedScorer scorer;
  final FakeRecorder recorder;
  late final SessionEngine engine;
}

// Timeline of the first sentence: 2 s start cue, 3 s clip, 3.8 s of recording
// (clip length plus the 0.8 s gap, as the plain loop waits), then the verdict.
const _firstVerdict = Duration(seconds: 2 + 3 + 3 + 1);

void main() {
  test('an attempt at or above the pass mark masters the sentence and moves on',
      () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt]);
      r.engine.start();
      async.elapse(_firstVerdict);

      expect(r.scorer.scored, ['s1']);
      expect(r.speaker.spoken.last, 'Score 85. Passed. Sentence 2.');
      expect(r.engine.index, 1);
      expect(r.store.indexes['three'], 1);
      expect(r.mastery.saved['three'], {'s1': Mastery.mastered});
    });
  });

  test('an attempt below the pass mark names the weakest part and loops again',
      () {
    fakeAsync((async) {
      final r = _Rig([weakAttempt]);
      r.engine.start();
      async.elapse(_firstVerdict);

      expect(r.speaker.spoken.last, 'Score 62. Work on pronunciation. Try again.');
      expect(r.engine.index, 0);
      expect(r.mastery.saved, isEmpty);

      async.elapse(const Duration(seconds: 6));
      expect(r.player.plays, ['s1', 's1']);
    });
  });

  test('a score exactly on the pass mark passes', () {
    fakeAsync((async) {
      final r = _Rig(
        [const AttemptScore(vocabulary: 70, pronunciation: 70, fluency: 70)],
      );
      r.engine.start();
      async.elapse(_firstVerdict);

      expect(r.engine.index, 1);
    });
  });

  test('next on an unpassed sentence refuses once, then a second press skips '
      'it and marks it skipped', () {
    fakeAsync((async) {
      final r = _Rig([weakAttempt]);
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.engine.next();
      async.elapse(const Duration(seconds: 1));
      expect(r.speaker.spoken.last, 'Not mastered yet. Press next again to skip.');
      expect(r.engine.index, 0);
      expect(r.mastery.saved, isEmpty);

      r.engine.next();
      async.elapse(const Duration(seconds: 1));
      expect(r.speaker.spoken.last, 'Sentence 2.');
      expect(r.engine.index, 1);
      expect(r.mastery.saved['three'], {'s1': Mastery.skipped});
    });
  });

  test('another command between two presses of next cancels the pending skip',
      () {
    fakeAsync((async) {
      final r = _Rig([weakAttempt]);
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.engine.next();
      async.elapse(const Duration(seconds: 3));
      r.engine.repeat();
      async.elapse(const Duration(seconds: 1));
      r.engine.next();
      async.elapse(const Duration(seconds: 1));

      expect(r.engine.index, 0);
      expect(
        r.speaker.spoken.where((c) => c.startsWith('Not mastered yet')).length,
        2,
      );
    });
  });

  test('a sentence passed earlier advances on one press of next', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt, weakAttempt]);
      r.engine.start();
      async.elapse(_firstVerdict);
      expect(r.engine.index, 1);

      r.engine.back();
      async.elapse(const Duration(seconds: 3));
      r.engine.next();
      async.elapse(const Duration(seconds: 1));

      expect(r.engine.index, 1);
      expect(r.speaker.spoken.last, 'Sentence 2.');
    });
  });

  test('a skipped sentence that is later passed is stored as mastered', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt]);
      r.engine.start();
      async.elapse(const Duration(seconds: 3));
      r.engine.next();
      async.elapse(const Duration(seconds: 1));
      r.engine.next();
      async.elapse(const Duration(seconds: 1));
      r.engine.back();
      // Back cue, clip, recording, verdict.
      async.elapse(const Duration(seconds: 2 + 3 + 3 + 1 + 1));

      expect(r.mastery.saved['three'], {'s1': Mastery.mastered});
    });
  });

  test('passing the last sentence stops the loop and says it was the last', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt]);
      r.store.indexes['three'] = 2;
      r.engine.start();
      async.elapse(_firstVerdict);

      expect(r.speaker.spoken.last, 'Score 85. Passed. That was the last sentence.');
      expect(r.engine.playing, isFalse);
      expect(r.mastery.saved['three'], {'s3': Mastery.mastered});
    });
  });

  test('a silent attempt is spoken as not heard and the sentence stays locked',
      () {
    fakeAsync((async) {
      final r = _Rig([const AttemptNotHeard()]);
      r.engine.start();
      async.elapse(_firstVerdict);

      expect(r.speaker.spoken.last, 'I did not hear you. Try again.');
      expect(r.engine.index, 0);
    });
  });

  test('a scoring failure is spoken and the session carries on', () {
    fakeAsync((async) {
      final r = _Rig([StateError('offline')]);
      r.engine.start();
      async.elapse(_firstVerdict);

      expect(r.speaker.spoken.last, 'Could not score that attempt.');
      expect(r.engine.index, 0);
      async.elapse(const Duration(seconds: 6));
      expect(r.player.plays, ['s1', 's1']);
    });
  });

  test('an unusable microphone turns scoring off and next moves on freely', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt], brokenMic: true);
      r.engine.start();
      async.elapse(const Duration(seconds: 7));
      expect(
        r.speaker.spoken,
        contains('The microphone is not available. Scoring is off.'),
      );

      r.engine.next();
      async.elapse(const Duration(seconds: 1));
      expect(r.engine.index, 1);
      expect(r.scorer.scored, isEmpty);
    });
  });

  test('a command while recording discards the attempt unscored', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt]);
      r.engine.start();
      async.elapse(const Duration(seconds: 7));
      expect(r.recorder.recording, isTrue);

      r.engine.pause();
      async.elapse(const Duration(seconds: 10));

      expect(r.recorder.recording, isFalse);
      expect(r.recorder.cancelled, 1);
      expect(r.scorer.scored, isEmpty);
    });
  });
  test('a refused next does not stay armed once the sentence is passed', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt, weakAttempt]);
      r.engine.start();
      async.elapse(const Duration(seconds: 3));
      r.engine.next();
      // The attempt on sentence 1 passes while the refusal is armed.
      async.elapse(const Duration(seconds: 9));
      expect(r.engine.index, 1);

      r.engine.next();
      async.elapse(const Duration(seconds: 1));

      expect(r.speaker.spoken.last, 'Not mastered yet. Press next again to skip.');
      expect(r.engine.index, 1);
    });
  });

  test('a miss speaks the word the model found unclear', () {
    fakeAsync((async) {
      const unclear = AttemptScore(
        vocabulary: 70,
        pronunciation: 48,
        fluency: 68,
        weakestWord: 'through',
      );
      final r = _Rig([unclear]);
      r.engine.start();
      async.elapse(_firstVerdict);

      expect(
        r.speaker.spoken.last,
        'Score 62. The word through was unclear. Try again.',
      );
    });
  });

  test('at the end of the pack the skipped sentences come back, then it ends',
      () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt]);
      r.store.indexes['three'] = 1;
      r.mastery.saved['three'] = {'s1': Mastery.skipped, 's2': Mastery.mastered};
      r.engine.start();
      // The resume cue, then s2 is mastered already so the loop would only
      // practise it; go to the last sentence and pass it.
      async.elapse(const Duration(seconds: 3));
      r.engine.next();
      async.elapse(const Duration(seconds: 1));
      expect(r.engine.index, 2);
      async.elapse(const Duration(seconds: 2 + 3 + 3 + 1));

      expect(
        r.speaker.spoken.last,
        'Score 85. Passed. You skipped 1 sentence. Sentence 1.',
      );
      expect(r.engine.index, 0);

      async.elapse(const Duration(seconds: 2 + 3 + 3 + 1 + 1));
      expect(
        r.speaker.spoken.last,
        'Score 85. Passed. That was the last sentence.',
      );
      expect(r.mastery.saved['three']!['s1'], Mastery.mastered);
    });
  });

  // The recording window, from the choice made for it:
  // "stop after 1 s of silence, at most twice the clip". The 3 s clip ends at
  // 5 s, so the fixed window would end at 8.8 s and the cap falls at 11 s.
  test('a slow speaker is recorded until a second after their last sound', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt]);
      r.engine.start();
      async.elapse(const Duration(seconds: 6));
      for (var i = 0; i < 35; i++) {
        r.recorder.voiceLevels.add(true);
        async.elapse(const Duration(milliseconds: 100));
      }
      // 9.5 s: past the fixed window, still recording.
      expect(r.recorder.recording, isTrue);
      expect(r.scorer.scored, isEmpty);

      async.elapse(const Duration(milliseconds: 800));
      expect(r.recorder.recording, isTrue);
      async.elapse(const Duration(milliseconds: 200));
      expect(r.recorder.recording, isFalse);
      async.elapse(const Duration(seconds: 1));
      expect(r.scorer.scored, ['s1']);
    });
  });

  test('a learner who never stops is cut off at twice the clip', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt]);
      r.engine.start();
      async.elapse(const Duration(seconds: 5));
      for (var i = 0; i < 59; i++) {
        r.recorder.voiceLevels.add(true);
        async.elapse(const Duration(milliseconds: 100));
      }
      // 10.9 s.
      expect(r.recorder.recording, isTrue);
      async.elapse(const Duration(milliseconds: 200));
      expect(r.recorder.recording, isFalse);
    });
  });

  // The setup page's promise: "a learner who says nothing by the clip's length
  // plus 0.8 seconds is told they were not heard".
  test('a learner who has said nothing is stopped at the plain window and not '
      'scored', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt], silent: true);
      r.engine.start();
      async.elapse(const Duration(milliseconds: 8700));
      expect(r.recorder.recording, isTrue);
      async.elapse(const Duration(milliseconds: 200));
      expect(r.recorder.recording, isFalse);
      expect(r.scorer.scored, isEmpty);
      expect(r.speaker.spoken.last, 'I did not hear you. Try again.');
    });
  });

  // Bug: a command that arrived before the microphone had opened found nothing
  // to cancel, so the microphone stayed on after the session was paused.
  test('pausing while the microphone is still opening leaves it off', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt], micOpens: const Duration(seconds: 1));
      r.engine.start();
      // The clip ends at 5 s; the microphone is open a second later.
      async.elapse(const Duration(milliseconds: 5500));
      r.engine.pause();
      async.elapse(const Duration(seconds: 10));

      expect(r.recorder.recording, isFalse);
      expect(r.scorer.scored, isEmpty);
    });
  });

  // Bug: a microphone that failed to open after the learner had moved on
  // turned scoring off and spoke over the next sentence.
  test('a microphone failure the learner has moved past changes nothing', () {
    fakeAsync((async) {
      final r = _Rig(
        [goodAttempt],
        brokenMic: true,
        micOpens: const Duration(seconds: 1),
      );
      r.engine.start();
      async.elapse(const Duration(milliseconds: 5500));
      r.engine.repeat();
      async.elapse(const Duration(seconds: 1));

      expect(
        r.speaker.spoken,
        isNot(contains('The microphone is not available. Scoring is off.')),
      );
      r.engine.next();
      async.elapse(const Duration(seconds: 1));
      expect(r.speaker.spoken.last, 'Not mastered yet. Press next again to skip.');
    });
  });

  // Bug: a recording that could not be read back ended the loop in silence
  // while the session still showed as playing.
  test('a recording that cannot be read is spoken as not scored', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt], unreadable: true);
      r.engine.start();
      async.elapse(_firstVerdict);

      expect(r.speaker.spoken.last, 'Could not score that attempt.');
      async.elapse(const Duration(seconds: 6));
      expect(r.player.plays, ['s1', 's1']);
    });
  });

  // Bug: a pause or stop that arrived while another command was still waiting
  // was undone, leaving a hidden session that looped and recorded.
  test('pausing while a passed sentence is being saved stays paused', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt], saves: const Duration(seconds: 1));
      r.engine.start();
      // The verdict falls at 8.8 s and the save ends at 9.8 s.
      async.elapse(_firstVerdict);
      r.engine.pause();
      async.elapse(const Duration(seconds: 30));

      expect(r.engine.playing, isFalse);
      expect(r.player.plays, ['s1']);
      expect(r.engine.index, 1);
    });
  });

  for (final command in ['repeat', 'next', 'back']) {
    test('stopping while $command waits for the microphone stays stopped', () {
      fakeAsync((async) {
        final r = _Rig([goodAttempt], micReleases: const Duration(seconds: 2));
        r.store.indexes['three'] = 1;
        r.engine.start();
        async.elapse(const Duration(seconds: 3));

        switch (command) {
          case 'repeat':
            r.engine.repeat();
          case 'next':
            r.engine.next();
          case 'back':
            r.engine.back();
        }
        async.elapse(const Duration(milliseconds: 100));
        r.engine.stop();
        async.elapse(const Duration(seconds: 30));

        expect(r.engine.playing, isFalse);
        expect(r.player.plays, ['s2']);
        expect(r.speaker.spoken, ['Resuming. Sentence 2 of 3. Scoring is on.']);
      });
    });
  }

  test('a command that arrives while the session is stopping does not restart '
      'it', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt], micReleases: const Duration(seconds: 2));
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.engine.stop();
      async.elapse(const Duration(milliseconds: 100));
      r.engine.repeat();
      async.elapse(const Duration(seconds: 30));

      expect(r.engine.playing, isFalse);
      expect(r.player.plays, ['s1']);
    });
  });

  // The Scoring screen's promise: "Press next twice to skip one you have not
  // passed; skipped sentences come back at the end".
  test('skipping the unpassed last sentence goes back to the first skipped one',
      () {
    fakeAsync((async) {
      final r = _Rig([weakAttempt]);
      r.store.indexes['three'] = 2;
      r.mastery.saved['three'] = {'s1': Mastery.skipped};
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.engine.next();
      async.elapse(const Duration(seconds: 1));
      expect(r.speaker.spoken.last, 'Not mastered yet. Press next again to skip.');
      r.engine.next();
      async.elapse(const Duration(seconds: 1));

      expect(r.speaker.spoken.last, 'You skipped 2 sentences. Sentence 1.');
      expect(r.engine.index, 0);
      expect(r.mastery.saved['three']!['s3'], Mastery.skipped);
    });
  });

  test('next on a passed last sentence goes back to a skipped one', () {
    fakeAsync((async) {
      final r = _Rig([weakAttempt]);
      r.store.indexes['three'] = 2;
      r.mastery.saved['three'] = {'s1': Mastery.skipped, 's3': Mastery.mastered};
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.engine.next();
      async.elapse(const Duration(seconds: 1));

      expect(r.speaker.spoken.last, 'You skipped 1 sentence. Sentence 1.');
      expect(r.engine.index, 0);
    });
  });

  // Bug: the earbuds stayed in call mode after the session had stopped playing,
  // so other apps' sound stayed affected.
  test('an interrupted clip lets go of the microphone', () {
    fakeAsync((async) {
      final r = _Rig([weakAttempt]);
      r.engine.start();
      // The miss is spoken from 8.8 s and the clip plays again from 10.8 s.
      async.elapse(const Duration(seconds: 11));
      expect(r.recorder.linkUp, isTrue);

      r.player.interrupt();
      async.elapse(const Duration(seconds: 1));

      expect(r.recorder.linkUp, isFalse);
    });
  });

  test('finishing the pack lets go of the microphone', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt]);
      r.store.indexes['three'] = 2;
      r.engine.start();
      async.elapse(_firstVerdict);

      expect(r.recorder.linkUp, isFalse);
    });
  });

  test('a microphone that fails to open is let go of', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt], brokenMic: true);
      r.engine.start();
      async.elapse(const Duration(seconds: 7));

      expect(r.recorder.linkUp, isFalse);
    });
  });
}
