// Intent (the task "Play your own try back to you"): "In Scored practice, a
// miss says the score and the unclear word, plays the learner's own try, then
// plays the original again. A third practice mode, Hear yourself, needs no
// key: each try is played back and then the original, until Next." "A command
// during playback stops it at once", and "playback must reach the earbuds at
// normal quality after the microphone is released".
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/pack/pack.dart';

import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

/// Writes what the learner hears into one list, in order.
class _Player extends FakePlayer {
  _Player(this.heard);

  final void Function(String) heard;
  Object? tryFails;
  var _inTry = false;

  @override
  Future<bool> play(Pack pack, Sentence sentence, {double speed = 1}) {
    heard('play ${sentence.id}');
    return super.play(pack, sentence, speed: speed);
  }

  @override
  Future<bool> playRecording(List<int> wav) async {
    if (tryFails != null) throw tryFails!;
    heard('try');
    _inTry = true;
    final completed = await super.playRecording(wav);
    _inTry = false;
    return completed;
  }

  @override
  Future<void> stop() {
    if (_inTry) heard('try cut');
    _inTry = false;
    return super.stop();
  }
}

class _Speaker extends FakeSpeaker {
  _Speaker(this.heard);

  final void Function(String) heard;

  @override
  Future<void> speak(String text, {String? language}) {
    heard('say $text');
    return super.speak(text, language: language);
  }
}

class _Tries implements PracticeLog {
  final of = <String>[];

  @override
  bool isNew(PracticeItem item) => false;

  @override
  bool backTomorrow(PracticeItem item) => false;

  @override
  Future<void> tried(
    PracticeItem item, {
    required Duration took,
    AttemptScore? marks,
    String? unclearWord,
  }) async => of.add(item.sentence.id);

  @override
  Future<void> passed(PracticeItem item) async {}

  @override
  Future<void> skipped(PracticeItem item) async {}
}

/// The three 3 s sentences, scored when [marks] are given and otherwise Hear
/// yourself. The start cue takes 2 s, the clip 3 s and the turn 3.8 s, so the
/// first turn ends 8.8 s in; a try takes 2 s.
class _Rig {
  _Rig({
    List<Object>? marks,
    bool silent = false,
    bool brokenMic = false,
    bool unreadable = false,
    Duration? timed,
    PracticeLog? practice,
  }) : recorder = FakeRecorder(
         silent: silent,
         broken: brokenMic,
         unreadable: unreadable,
       ),
       scorer = ScriptedScorer(marks ?? []) {
    final scoring = marks == null
        ? null
        : Scoring(recorder: recorder, scorer: scorer, mastery: MemoryMastery());
    final pack = threeSentencePack();
    engine = timed == null
        ? SessionEngine(
            pack: pack,
            player: player,
            speaker: speaker,
            store: MemoryStore(),
            scoring: scoring,
            hearYourself: marks == null ? recorder : null,
            practice: practice,
          )
        : SessionEngine.timed(
            items: [for (final s in pack.sentences) PracticeItem(pack, s)],
            length: timed,
            player: player,
            speaker: speaker,
            store: MemoryStore(),
            scoring: scoring,
            hearYourself: marks == null ? recorder : null,
            practice: practice,
          );
    engine.states.listen(states.add);
  }

  final sounds = <String>[];

  /// The sounds that started while the earbuds were still in call mode.
  final overCallLink = <String>[];
  late final _Player player = _Player(_heard);
  late final _Speaker speaker = _Speaker(_heard);
  final FakeRecorder recorder;
  final ScriptedScorer scorer;
  late final SessionEngine engine;
  final states = <SessionState>[];

  void _heard(String sound) {
    sounds.add(sound);
    if (recorder.linkUp && sound != 'try cut') overCallLink.add(sound);
  }

  List<String> get phases {
    final phases = <String>[];
    for (final s in states) {
      if (phases.isEmpty || phases.last != s.phase.name) {
        phases.add(s.phase.name);
      }
    }
    return phases;
  }
}

const _unclear = AttemptScore(
  vocabulary: 70,
  pronunciation: 48,
  fluency: 68,
  weakestWord: 'station',
);

/// Into the first try of Hear yourself.
const _inTheTry = Duration(milliseconds: 9500);

void main() {
  test('a miss says the score and the word, plays the try, then the original; '
      'a pass plays no try', () {
    fakeAsync((async) {
      final r = _Rig(marks: [_unclear, goodAttempt]);
      r.engine.start();
      async.elapse(const Duration(seconds: 26));

      expect(r.sounds.take(7), [
        'say Starting. Sentence 1 of 3. Scoring is on.',
        'play s1',
        'say Score 62. The word station was unclear. You said:',
        'try',
        'play s1',
        'say Score 85. Passed. Sentence 2.',
        'play s2',
      ]);
      // The take heard back is the one the scorer marked.
      expect(r.player.recordings, [
        [1, 2, 3, 4],
      ]);
      expect(r.overCallLink, isEmpty);
    });
  });

  test('Hear yourself plays each try and then the original, marking nothing, '
      'until Next', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 20));

      expect(r.sounds, [
        'say Starting. Sentence 1 of 3.',
        'play s1',
        'try',
        'play s1',
        'try',
        'play s1',
      ]);
      expect(r.phases.take(5), [
        'listen',
        'yourTurn',
        'youSaid',
        'listen',
        'yourTurn',
      ]);
      expect(r.overCallLink, isEmpty);
      expect(r.engine.index, 0);

      r.engine.next();
      async.elapse(const Duration(seconds: 3));

      expect(r.sounds.sublist(6), ['say Sentence 2.', 'play s2']);
      expect(r.engine.summary.passed, 1);
      expect(r.engine.summary.scored, isFalse);
    });
  });

  test('a silent turn is not played back', () {
    fakeAsync((async) {
      final r = _Rig(silent: true);
      r.engine.start();
      async.elapse(const Duration(seconds: 16));

      expect(r.sounds.take(4), [
        'say Starting. Sentence 1 of 3.',
        'play s1',
        'say I did not hear you. Try again.',
        'play s1',
      ]);
      expect(r.player.recordings, isEmpty);
      expect(r.overCallLink, isEmpty);
    });
  });

  test('without a microphone Hear yourself says so and keeps looping', () {
    fakeAsync((async) {
      final r = _Rig(brokenMic: true);
      r.engine.start();
      async.elapse(const Duration(seconds: 20));

      expect(r.sounds.take(4), [
        'say Starting. Sentence 1 of 3.',
        'play s1',
        'say The microphone is not available. Your try cannot be played back.',
        'play s1',
      ]);
      expect(r.sounds.where((s) => s.contains('microphone')), hasLength(1));
      expect(r.sounds, isNot(contains('try')));
    });
  });

  for (final (name, command, after) in [
    ('repeat', (SessionEngine e) => e.repeat(), ['play s1']),
    ('next', (SessionEngine e) => e.next(), ['say Sentence 2.']),
    ('back', (SessionEngine e) => e.back(), ['say First sentence.']),
    ('pause', (SessionEngine e) => e.pause(), <String>[]),
    ('stop', (SessionEngine e) => e.stop(), <String>[]),
  ]) {
    test('$name during the try cuts it off at once', () {
      fakeAsync((async) {
        final r = _Rig();
        r.engine.start();
        async.elapse(_inTheTry);
        expect(r.sounds.last, 'try');

        command(r.engine);
        async.flushMicrotasks();

        expect(r.sounds.sublist(3), ['try cut', ...after]);
      });
    });
  }

  test('earbuds unplugged during the try pause the session, so nothing comes '
      'out of the loudspeaker', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(_inTheTry);

      r.player.interrupt();
      async.elapse(const Duration(minutes: 1));

      expect(r.sounds.last, 'try');
      expect(r.engine.playing, isFalse);
    });
  });

  test('a try that cannot be played leaves the session looping', () {
    fakeAsync((async) {
      final r = _Rig()..player.tryFails = StateError('no decoder');
      r.engine.start();
      async.elapse(const Duration(seconds: 10));

      expect(r.sounds, [
        'say Starting. Sentence 1 of 3.',
        'play s1',
        'play s1',
      ]);
      expect(r.engine.playing, isTrue);
    });
  });

  // docs/review.md: the history holds one line per try, a try being one full
  // play with the learner's turn after it.
  test('a try whose playback is interrupted is still counted once', () {
    fakeAsync((async) {
      final tries = _Tries();
      final r = _Rig(practice: tries);
      r.engine.start();
      async.elapse(_inTheTry);

      r.player.interrupt();
      async.elapse(const Duration(seconds: 1));
      r.engine.resume();
      async.elapse(const Duration(seconds: 1));

      expect(tries.of, ['s1']);
    });
  });

  test('a take that cannot be read back is said, the microphone released and '
      'the sentence played again', () {
    fakeAsync((async) {
      final r = _Rig(unreadable: true);
      r.engine.start();
      async.elapse(const Duration(seconds: 12));

      expect(r.sounds.take(4), [
        'say Starting. Sentence 1 of 3.',
        'play s1',
        'say Could not play back that try.',
        'play s1',
      ]);
      expect(r.overCallLink, isEmpty);
    });
  });

  test('a session out of time still plays the original after the try, then '
      'ends', () {
    fakeAsync((async) {
      final r = _Rig(timed: const Duration(seconds: 5));
      r.engine.start();
      async.elapse(const Duration(minutes: 1));

      expect(r.sounds, [
        'say Starting. 0 minutes. Sentence 1.',
        'play s1',
        'try',
        'play s1',
      ]);
      expect(r.states.last.over, isTrue);
    });
  });
}
