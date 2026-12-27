// Intent (the owner's words): "Coach commands said by a person are heard in
// time far more often, and the learner can tell when one was not heard". A
// spoken command is answered with a tone and words that name what was done;
// speech that was noticed and not acted on is answered with a low tone and
// "Say that again.", with time to answer, and after a second miss the commands
// are named. With scoring on, a take that is really a command is never sent
// to the scorer.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/voice/voice_command.dart';

import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

/// Tones and words in the order the learner would hear them.
class _Ear implements CueTones, CueSpeaker {
  final heard = <String>[];
  final speaker = FakeSpeaker();

  @override
  Future<void> play(CueTone tone) async => heard.add('(${tone.name})');

  @override
  Future<void> speak(String text, {String? language}) {
    heard.add(text);
    return speaker.speak(text);
  }

  @override
  Future<void> stop() => speaker.stop();
}

class _Rig {
  /// With [outcomes] the session scores each attempt from that script, and
  /// [holds] answers whether a take is a command.
  _Rig({List<Object>? outcomes, bool holds = false}) {
    scorer = outcomes == null ? null : ScriptedScorer(outcomes);
    engine = SessionEngine(
      pack: threeSentencePack(),
      player: player,
      speaker: ear,
      tones: ear,
      store: MemoryStore(),
      scoring: scorer == null
          ? null
          : Scoring(
              recorder: FakeRecorder(),
              scorer: scorer!,
              mastery: MemoryMastery(),
              holdsCommand: (wav, sentence) async => holds,
            ),
    );
  }

  final player = FakePlayer();
  final ear = _Ear();
  late final ScriptedScorer? scorer;
  late final SessionEngine engine;

  Future<void> hear(VoiceCommand c) =>
      applyVoiceCommand(engine, c, stop: () async {});

  /// What was heard after [from].
  List<String> since(int from) => ear.heard.sublist(from);
}

const _second = Duration(seconds: 1);

void main() {
  const answers = {
    VoiceCommand.repeat: 'Again.',
    VoiceCommand.next: 'Next. Sentence 3.',
    VoiceCommand.back: 'Back. Sentence 1.',
    VoiceCommand.skip: 'Skipped. Sentence 3.',
    VoiceCommand.pause: 'Paused.',
    VoiceCommand.resume: 'Going on.',
    VoiceCommand.whereAmI: 'Sentence 2 of 3, Three.',
  };
  for (final MapEntry(key: command, value: words) in answers.entries) {
    test('a spoken ${command.name} gets the rising tone, then "$words"', () {
      fakeAsync((async) {
        final r = _Rig();
        r.engine.start();
        async.elapse(_second * 3);
        r.engine.next();
        async.elapse(_second * 3);
        final before = r.ear.heard.length;

        r.hear(command);
        async.elapse(_second);

        expect(r.since(before), ['(heard)', words]);
      });
    });
  }

  test('an earbud press is answered as before, without a tone or a new word',
      () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(_second * 3);
      final before = r.ear.heard.length;

      r.engine.next();
      async.elapse(_second * 3);
      r.engine.back();
      async.elapse(_second * 3);

      expect(r.since(before), ['Sentence 2.', 'Sentence 1.']);
    });
  });

  test('a miss asks again, waits four seconds for the answer, then goes on',
      () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(_second * 3);
      final before = r.ear.heard.length;
      final plays = r.player.plays.length;

      r.engine.askAgain();
      // Two seconds of words, then the wait.
      async.elapse(const Duration(milliseconds: 5900));
      expect(r.since(before), ['(notHeard)', 'Say that again.']);
      expect(r.player.plays.length, plays, reason: 'still waiting');

      async.elapse(const Duration(milliseconds: 200));
      expect(r.player.plays.length, plays + 1);
      expect(r.engine.index, 0);
    });
  });

  test('the second miss names the commands, and never as something to obey',
      () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(_second * 3);
      final before = r.ear.heard.length;

      r.engine.askAgain(hint: true);
      async.elapse(_second);

      expect(r.since(before), [
        '(notHeard)',
        'Say next, back, repeat, skip, pause, resume or stop after Coach. '
            'The earbud button works too.',
      ]);
      // The microphone can hear the phone's speaker.
      expect(
        commandsHint,
        isNot(matches(RegExp(
            r'coach\W+(next|back|repeat|skip|pause|resume|stop)',
            caseSensitive: false))),
      );
    });
  });

  test('a miss while paused is answered and stays paused', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(_second * 3);
      r.hear(VoiceCommand.pause);
      async.elapse(_second * 3);
      final before = r.ear.heard.length;
      final plays = r.player.plays.length;

      r.engine.askAgain();
      async.elapse(_second * 30);

      expect(r.since(before), ['(notHeard)', 'Say that again.']);
      expect(r.engine.playing, isFalse);
      expect(r.player.plays.length, plays);
    });
  });

  test('a miss after the first stop leaves the stop waiting for its second', () {
    fakeAsync((async) {
      final r = _Rig();
      var ended = 0;
      r.engine.start();
      async.elapse(_second * 3);
      Future<void> stop() => applyVoiceCommand(r.engine, VoiceCommand.stop,
          stop: () async => ended++);

      stop();
      async.elapse(_second * 3);
      r.engine.askAgain();
      async.elapse(_second * 3);
      stop();
      async.elapse(_second);

      expect(ended, 1);
    });
  });

  test('a miss between a refused next and its repeat still skips', () {
    fakeAsync((async) {
      final r = _Rig(outcomes: [weakAttempt]);
      r.engine.start();
      async.elapse(_second * 3);
      r.hear(VoiceCommand.next);
      async.elapse(_second);
      expect(r.engine.index, 0, reason: 'refused');

      r.engine.askAgain();
      async.elapse(_second * 3);
      r.hear(VoiceCommand.next);
      async.elapse(_second);

      expect(r.engine.index, 1);
      expect(r.ear.heard.last, 'Skipped. Sentence 2.');
    });
  });

  test('every command and press is counted, so a late answer can be told', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(_second * 3);
      final counts = <int>{r.engine.actions};
      for (final act in [
        r.engine.repeat,
        r.engine.next,
        r.engine.back,
        r.engine.skip,
        r.engine.pause,
        r.engine.resume,
        r.engine.whereAmI,
        r.engine.howAmIDoing,
        r.engine.stopOrAsk,
      ]) {
        act();
        async.elapse(_second * 3);
        counts.add(r.engine.actions);
      }

      expect(counts.length, 10, reason: 'each one moved the count on');
    });
  });

  test('a take that is a command is not sent to the scorer', () {
    fakeAsync((async) {
      final r = _Rig(outcomes: [goodAttempt], holds: true);
      r.engine.start();
      // Start cue, clip, the learner's take to 8.8 s, then the grace second.
      async.elapse(_second * 10);

      expect(r.scorer!.scored, isEmpty);
      // The listener did not act on it, so it is asked for again.
      expect(r.ear.heard, containsAllInOrder(['(notHeard)', 'Say that again.']));
      expect(r.engine.index, 0);
    });
  });

  test('a take held back stays quiet when the listener acts on it', () {
    fakeAsync((async) {
      final r = _Rig(outcomes: [goodAttempt], holds: true);
      r.engine.start();
      // The take ends 8.8 s in; the listener answers within its grace second.
      async.elapse(const Duration(milliseconds: 9300));
      expect(r.scorer!.scored, isEmpty);
      r.hear(VoiceCommand.pause);
      async.elapse(_second * 10);

      expect(r.scorer!.scored, isEmpty);
      expect(r.ear.heard, isNot(contains('Say that again.')));
      expect(r.engine.playing, isFalse);
    });
  });

  test('a take that is not a command is scored as before', () {
    fakeAsync((async) {
      final r = _Rig(outcomes: [goodAttempt]);
      r.engine.start();
      async.elapse(_second * 10);

      expect(r.scorer!.scored, ['s1']);
    });
  });
}
