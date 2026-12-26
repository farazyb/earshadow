// Intent (the captain's words): "the wake word Coach followed by repeat,
// next, back, skip, pause, resume, stop, where am I and how am I doing, and
// acts on them". Each command must change the session the way its name says,
// and the keyword file the spotter loads must hold exactly these commands,
// each behind the wake word.
//
// With scoring on (the captain's ask to make the two features work together:
// "check voice skip and next against the mastery gate's confirmed skip, and
// check howAmIDoing") a spoken next is held back as a pressed one is, a spoken
// skip is recorded as a skip, and how am I doing reports scores.
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/voice/voice_command.dart';

import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

class _Rig {
  /// With [outcomes] the session scores each attempt from that script.
  _Rig([List<Object>? outcomes]) {
    engine = SessionEngine(
      pack: threeSentencePack(),
      player: player,
      speaker: speaker,
      store: store,
      scoring: outcomes == null
          ? null
          : Scoring(
              recorder: FakeRecorder(),
              scorer: ScriptedScorer(outcomes),
              mastery: mastery,
            ),
    );
  }

  final mastery = MemoryMastery();

  final player = FakePlayer();
  final speaker = FakeSpeaker();
  final store = MemoryStore();
  late final SessionEngine engine;
  var stopped = 0;

  Future<void> hear(VoiceCommand c) =>
      applyVoiceCommand(engine, c, stop: () async => stopped++);
}

void main() {
  test('keywords.txt holds each command behind the wake word, named as the app expects',
      () {
    final lines = File('assets/voice/keywords.txt')
        .readAsLinesSync()
        .where((l) => l.trim().isNotEmpty)
        .toList();
    final names = [for (final l in lines) l.split('@').last.trim()];
    expect(names, [for (final c in VoiceCommand.values) c.keywordName]);
    // "COACH" is the three pieces CO, A, CH in the model's vocabulary.
    for (final l in lines) {
      expect(l, startsWith('▁CO A CH '));
    }
  });

  test('keyword names map back to commands, and unknown names to nothing', () {
    expect(VoiceCommand.fromKeywordName('coach_where_am_i'),
        VoiceCommand.whereAmI);
    expect(VoiceCommand.fromKeywordName('coach_how_am_i_doing'),
        VoiceCommand.howAmIDoing);
    expect(VoiceCommand.fromKeywordName('next'), isNull);
  });

  test('next, skip and back move one sentence, each with its own cue', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.hear(VoiceCommand.next);
      async.elapse(const Duration(seconds: 3));
      expect(r.engine.index, 1);
      expect(r.speaker.spoken.last, 'Next. Sentence 2.');

      r.hear(VoiceCommand.skip);
      async.elapse(const Duration(seconds: 3));
      expect(r.engine.index, 2);
      expect(r.speaker.spoken.last, 'Skipped. Sentence 3.');

      r.hear(VoiceCommand.back);
      async.elapse(const Duration(seconds: 3));
      expect(r.engine.index, 1);
      expect(r.speaker.spoken.last, 'Back. Sentence 2.');
    });
  });

  test('repeat restarts the current sentence without moving', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 7));
      final before = r.player.plays.length;

      r.hear(VoiceCommand.repeat);
      // The two-second answer, then the clip.
      async.elapse(const Duration(milliseconds: 2100));

      expect(r.speaker.spoken.last, 'Again.');
      expect(r.engine.index, 0);
      expect(r.player.plays.length, before + 1);
    });
  });

  test('pause says so and goes quiet; resume carries on with the same sentence',
      () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));
      r.hear(VoiceCommand.next);
      async.elapse(const Duration(seconds: 12));
      final loopsBeforePause = r.engine.state.loops;
      expect(loopsBeforePause, greaterThan(0));

      r.hear(VoiceCommand.pause);
      async.elapse(const Duration(seconds: 5));
      expect(r.engine.playing, isFalse);
      expect(r.speaker.spoken.last, 'Paused.');
      final playsWhilePaused = r.player.plays.length;
      async.elapse(const Duration(seconds: 30));
      expect(r.player.plays.length, playsWhilePaused);

      r.hear(VoiceCommand.resume);
      async.elapse(const Duration(seconds: 3));
      expect(r.speaker.spoken.last, 'Going on.');
      expect(r.engine.playing, isTrue);
      expect(r.engine.index, 1);
      expect(r.engine.state.loops, loopsBeforePause,
          reason: 'resume carries on; it does not restart the count');
      expect(r.player.plays.length, playsWhilePaused + 1);
    });
  });

  // The captain's choice on the misheard-stop question: "Two-step stop: the
  // first pauses, a second one ends". A stop heard by mistake in voice run 8
  // ("Coach, back" taken for stop) ended a screen-off session.
  test('the first stop only pauses and says how to end; the second ends', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.hear(VoiceCommand.stop);
      async.elapse(const Duration(seconds: 2));
      expect(r.stopped, 0);
      expect(r.engine.playing, isFalse);
      expect(r.speaker.spoken.last, stopPrompt);

      r.hear(VoiceCommand.stop);
      async.elapse(const Duration(seconds: 2));
      expect(r.stopped, 1);
    });
  });

  test('resume after the first stop cancels it: the next stop pauses again', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.hear(VoiceCommand.stop);
      async.elapse(const Duration(seconds: 2));
      r.hear(VoiceCommand.resume);
      async.elapse(const Duration(seconds: 2));
      expect(r.engine.playing, isTrue);

      r.hear(VoiceCommand.stop);
      async.elapse(const Duration(seconds: 2));
      expect(r.stopped, 0, reason: 'a stop after resume is a first stop');
      expect(r.engine.playing, isFalse);
    });
  });

  test('the stop prompt never says the wake word right before stop', () {
    // The microphone can hear the phone's speaker; "Coach stop" in the
    // prompt would end the session by itself.
    expect(stopPrompt, isNot(matches(RegExp(r'coach\W+stop', caseSensitive: false))));
  });

  test('a clip interrupted after the first stop and a resume does not leave'
      ' the stop pending', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.hear(VoiceCommand.stop);
      async.elapse(const Duration(seconds: 2));
      r.hear(VoiceCommand.resume);
      async.elapse(const Duration(seconds: 2));
      r.player.interrupt();
      async.elapse(const Duration(seconds: 1));
      expect(r.engine.playing, isFalse, reason: 'the interruption halts playback');

      r.hear(VoiceCommand.stop);
      async.elapse(const Duration(seconds: 2));
      expect(r.stopped, 0, reason: 'a stop after an interruption is a first stop');
      expect(r.speaker.spoken.last, stopPrompt);
    });
  });

  test('a pause said after the first stop cancels it: the next stop asks', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.hear(VoiceCommand.stop);
      async.elapse(const Duration(seconds: 2));
      r.hear(VoiceCommand.pause);
      async.elapse(const Duration(seconds: 2));
      r.hear(VoiceCommand.stop);
      async.elapse(const Duration(seconds: 2));

      expect(r.stopped, 0);
      expect(r.speaker.spoken.last, stopPrompt);
    });
  });

  test('where am I speaks the position and keeps looping the same sentence',
      () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));
      r.hear(VoiceCommand.next);
      async.elapse(const Duration(seconds: 3));

      r.hear(VoiceCommand.whereAmI);
      async.elapse(const Duration(seconds: 6));

      expect(r.speaker.spoken.last, 'Sentence 2 of 3, Three.');
      expect(r.engine.index, 1);
      expect(r.engine.playing, isTrue);
    });
  });

  test('how am I doing counts each sentence once however often it is revisited',
      () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));
      for (final c in [
        VoiceCommand.next,
        VoiceCommand.back,
        VoiceCommand.next,
        VoiceCommand.back,
        VoiceCommand.next,
        VoiceCommand.next,
      ]) {
        r.hear(c);
        async.elapse(const Duration(seconds: 3));
      }

      r.hear(VoiceCommand.howAmIDoing);
      async.elapse(const Duration(seconds: 3));

      expect(r.speaker.spoken.last, startsWith('2 of 3 sentences practised.'));
    });
  });

  test('how am I doing counts sentences and plays, and keeps looping', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      // 2 s cue, then plays start at 2 s and 8.8 s: two plays of sentence 1.
      async.elapse(const Duration(seconds: 12));
      r.hear(VoiceCommand.next);
      async.elapse(const Duration(seconds: 6));
      expect(r.engine.state.loops, 1);

      r.hear(VoiceCommand.howAmIDoing);
      async.elapse(const Duration(seconds: 3));

      expect(
        r.speaker.spoken.last,
        '1 of 3 sentences practised. 1 play of this sentence, 3 in this session.',
      );
      expect(r.engine.playing, isTrue);
    });
  });

  test('a spoken next on an unpassed sentence is refused in words for a voice, '
      'and said again it skips', () {
    fakeAsync((async) {
      final r = _Rig([weakAttempt]);
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.hear(VoiceCommand.next);
      async.elapse(const Duration(seconds: 1));
      expect(r.speaker.spoken.last, spokenSkipPrompt);
      expect(r.engine.index, 0);
      expect(r.mastery.saved, isEmpty);

      r.hear(VoiceCommand.next);
      async.elapse(const Duration(seconds: 1));
      expect(r.engine.index, 1);
      expect(r.mastery.saved['three'], {'s1': Mastery.skipped});
    });
  });

  test('the spoken refusal never says the wake word right before a command', () {
    // The microphone can hear the phone's speaker; "Coach next" or "Coach
    // skip" in the prompt would skip the sentence by itself.
    expect(
      spokenSkipPrompt,
      isNot(matches(RegExp(r'coach\W+(next|skip)', caseSensitive: false))),
    );
  });

  test('a spoken skip moves at once, is recorded, and the skipped sentences '
      'come back at the end', () {
    fakeAsync((async) {
      final r = _Rig([weakAttempt]);
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.hear(VoiceCommand.skip);
      async.elapse(const Duration(seconds: 1));
      expect(r.engine.index, 1);
      expect(r.speaker.spoken.last, 'Skipped. Sentence 2.');
      expect(r.mastery.saved['three'], {'s1': Mastery.skipped});

      r.hear(VoiceCommand.skip);
      async.elapse(const Duration(seconds: 3));
      r.hear(VoiceCommand.skip);
      async.elapse(const Duration(seconds: 1));

      expect(r.engine.index, 0);
      expect(
        r.speaker.spoken.last,
        'Skipped. You skipped 3 sentences. Sentence 1.',
      );
    });
  });

  test('how am I doing reports sentences passed and skipped and the last score',
      () {
    fakeAsync((async) {
      final r = _Rig([weakAttempt]);
      r.engine.start();
      // Start cue, clip, recording, verdict.
      async.elapse(const Duration(seconds: 10));

      r.hear(VoiceCommand.howAmIDoing);
      async.elapse(const Duration(seconds: 1));
      expect(
        r.speaker.spoken.last,
        '0 of 3 sentences passed, 0 skipped. '
        'Your last score on this sentence was 62.',
      );

      r.hear(VoiceCommand.skip);
      async.elapse(const Duration(seconds: 1));
      r.hear(VoiceCommand.howAmIDoing);
      async.elapse(const Duration(seconds: 1));
      expect(
        r.speaker.spoken.last,
        '0 of 3 sentences passed, 1 skipped. No score yet for this sentence.',
      );
    });
  });

  test('how am I doing counts a passed sentence, also one passed before this '
      'session', () {
    fakeAsync((async) {
      final r = _Rig([weakAttempt]);
      r.mastery.saved['three'] = {'s1': Mastery.mastered};
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.hear(VoiceCommand.howAmIDoing);
      async.elapse(const Duration(seconds: 1));

      expect(
        r.speaker.spoken.last,
        '1 of 3 sentences passed, 0 skipped. You have passed this sentence.',
      );
    });
  });
}
