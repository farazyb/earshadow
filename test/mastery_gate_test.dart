// Intents: the ask for "shadowing scores and the mastery gate", with its gate
// choice "soft: after passing, or by a confirmed skip marked not yet mastered"
// and spec 4.1 "only when the system detects a defined proficiency threshold
// does the application unlock the subsequent chunk".
//
// The turn's timing follows the approved plan for clearer practice, so that "a
// learner can start and finish repeating a sentence of one to three seconds
// without being cut off or told they were not heard": "Begin: 7 s from when
// the microphone really records. Finish: the larger of 10 s and 3 times the
// clip, from the first sound. End: 1.5 s of quiet", a turn tone once
// recording has started with levels ignored for the first 0.25 s, and "If
// nothing is said, keep 'I did not hear you. Try again.' and play the sentence
// again".
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/pack/pack.dart';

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
    Pack? pack,
    CueTones? tones,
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
      pack: pack ?? threeSentencePack(),
      player: player,
      speaker: speaker,
      store: store,
      tones: tones,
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

const _tick = Duration(milliseconds: 100);

Duration _ms(int milliseconds) => Duration(milliseconds: milliseconds);

/// The learner is heard for [length], one level reading each tenth of a second.
void _speak(FakeAsync async, _Rig r, Duration length) {
  for (var i = 0; i < length.inMilliseconds ~/ 100; i++) {
    r.recorder.voiceLevels.add(true);
    async.elapse(_tick);
  }
}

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

      expect(
        r.speaker.spoken.last,
        'Score 62. Work on pronunciation. You said:',
      );
      expect(r.engine.index, 0);
      expect(r.mastery.saved, isEmpty);

      async.elapse(const Duration(seconds: 6));
      expect(r.player.plays, ['s1', FakePlayer.tryPlay, 's1']);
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

  // Intent (the task "Bring the tried Earshadow draft into the main version"):
  // "never score a missed command as a sentence". The outcome is the model's
  // reply in the phone trial to a "Coach, back" that neither listener heard.
  test('a take with none of the sentence\'s words gets no score and counts as '
      'no miss', () {
    fakeAsync((async) {
      final r = _Rig([
        const AttemptScore(
          vocabulary: 0,
          pronunciation: 0,
          fluency: 0,
          weakestWord: 'station',
        ),
        weakAttempt,
      ]);
      r.engine.start();
      async.elapse(_firstVerdict);

      expect(
        r.speaker.spoken.last,
        'That was not the sentence. Try again.',
      );
      expect(r.mastery.saved, isEmpty);
      expect(r.engine.index, 0);

      // The next take is the first miss: the slow play comes only at a second.
      async.elapse(const Duration(seconds: 25));
      expect(r.player.recordings, isNotEmpty);
      expect(r.speaker.spoken.where((c) => c.startsWith('Score 0')), isEmpty);
      expect(r.player.plays.take(4), ['s1', 's1', FakePlayer.tryPlay, 's1']);
      expect(r.player.speeds.take(3), [1, 1, 1]);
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
        'Score 62. The word through was unclear. You said:',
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

  test('a learner has 7 s from when the microphone records to begin, then '
      'hears they were not heard and the sentence plays again', () {
    fakeAsync((async) {
      // In the phone trial the earbuds' microphone began 0.7 s after the clip.
      final r = _Rig([goodAttempt], silent: true, micOpens: _ms(700));
      r.engine.start();
      // The clip ends at 5 s and the microphone records from 5.7 s.
      async.elapse(_ms(12600));
      expect(r.recorder.recording, isTrue);
      async.elapse(_ms(200));
      expect(r.recorder.recording, isFalse);
      expect(r.scorer.scored, isEmpty);
      expect(r.speaker.spoken.last, 'I did not hear you. Try again.');

      async.elapse(const Duration(seconds: 2));
      expect(r.player.plays, ['s1', 's1']);
    });
  });

  test('a short sentence begun late, said slowly with a pause, is scored', () {
    fakeAsync((async) {
      final pack = bundledPack('everyday');
      // "I do not understand.", 1.655 s.
      final r = _Rig([goodAttempt], pack: pack, silent: true);
      r.store.indexes[pack.id] = 8;
      r.engine.start();
      async.elapse(_ms(2000 + 1655));
      // Begins 6.9 s into the turn and takes twice the clip, pausing 1.2 s.
      async.elapse(_ms(6900));
      _speak(async, r, _ms(1100));
      async.elapse(_ms(1200));
      _speak(async, r, _ms(1100));
      expect(r.recorder.recording, isTrue);

      async.elapse(const Duration(seconds: 2));
      expect(r.scorer.scored, ['s009']);
      expect(r.speaker.spoken, isNot(contains('I did not hear you. Try again.')));
    });
  });

  test('the turn ends 1.5 s after the last sound', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt], silent: true);
      r.engine.start();
      async.elapse(_ms(6000));
      _speak(async, r, _ms(3500));
      // The last sound was at 9.4 s.
      async.elapse(_ms(1300));
      expect(r.recorder.recording, isTrue);
      async.elapse(_ms(200));
      expect(r.recorder.recording, isFalse);
      async.elapse(const Duration(seconds: 1));
      expect(r.scorer.scored, ['s1']);
    });
  });

  test('a learner who never stops is cut off 10 s after their first sound', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt], silent: true);
      r.engine.start();
      // The 3 s clip's turn begins at 5 s; the first sound comes 4 s later.
      async.elapse(_ms(9000));
      _speak(async, r, _ms(9900));
      expect(r.recorder.recording, isTrue);
      _speak(async, r, _ms(200));
      expect(r.recorder.recording, isFalse);
    });
  });

  test('a long sentence gets three times its length to finish', () {
    fakeAsync((async) {
      // The reading's first sentence runs 9.83 s.
      final r = _Rig([goodAttempt], pack: bundledPack('gettysburg'),
          silent: true);
      r.engine.start();
      async.elapse(_ms(2000 + 9830 + 1000));
      _speak(async, r, _ms(29400));
      expect(r.recorder.recording, isTrue);
      _speak(async, r, _ms(200));
      expect(r.recorder.recording, isFalse);
    });
  });

  test('the turn tone plays once the microphone records, and a sound in the '
      'first quarter second is not taken for speech', () {
    fakeAsync((async) {
      final tones = FakeTones();
      final r = _Rig([goodAttempt],
          tones: tones, silent: true, micOpens: _ms(700));
      r.engine.start();
      async.elapse(_ms(5600));
      expect(tones.played, isEmpty);
      async.elapse(_ms(100));
      expect(tones.played, [CueTone.yourTurn]);

      async.elapse(_ms(200));
      r.recorder.voiceLevels.add(true);
      async.elapse(const Duration(seconds: 7));
      expect(r.scorer.scored, isEmpty);
      expect(r.speaker.spoken.last, 'I did not hear you. Try again.');
    });
  });

  test('speech just after the first quarter second counts', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt], tones: FakeTones(), silent: true);
      r.engine.start();
      async.elapse(_ms(5300));
      r.recorder.voiceLevels.add(true);
      async.elapse(const Duration(seconds: 2));
      expect(r.scorer.scored, ['s1']);
    });
  });

  test('a turn tone that is slow to play is still not taken for speech', () {
    fakeAsync((async) {
      final r = _Rig([goodAttempt], tones: FakeTones(_ms(400)), silent: true);
      r.engine.start();
      // Its end, at 0.4 s into the turn, can show in the reading after it.
      async.elapse(_ms(5450));
      r.recorder.voiceLevels.add(true);
      async.elapse(const Duration(seconds: 7));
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

  // docs/scoring.md, The gate: in a pack run, a skip on the last sentence goes
  // back to the first skipped sentence.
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
      // The miss is spoken from 8.8 s, the try plays from 10.8 s and the clip
      // again from 12.8 s.
      async.elapse(const Duration(seconds: 14));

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
