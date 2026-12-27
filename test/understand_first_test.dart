// Intent (the task "Give new sentences a meaning and a slow play first"): a new
// sentence is introduced once, with a short cue, its meaning in the chosen
// language, a play at 75% speed and a turn without a score, then the normal
// scored round. Without a model or voice the session skips the meaning and
// says so once; slow first can be turned off; after two misses in a row the
// slow play comes back once.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/meaning/meaning_models.dart';
import 'package:screenless_shadowing/meaning/saved_meanings.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/review/review_book.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_translator.dart';
import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

class _Speaker extends FakeSpeaker {
  _Speaker(this.events);

  final List<String> events;

  @override
  Future<void> speak(String text, {String? language}) {
    events.add(language == null ? 'say $text' : 'say in $language: $text');
    return super.speak(text, language: language);
  }
}

class _Player extends FakePlayer {
  _Player(this.events);

  final List<String> events;

  @override
  Future<bool> play(Pack pack, Sentence sentence, {double speed = 1}) {
    events.add('play ${sentence.id} at $speed');
    return super.play(pack, sentence, speed: speed);
  }
}

class _Recorder extends FakeRecorder {
  _Recorder(this.events);

  final List<String> events;

  @override
  Future<void> start() {
    events.add('record');
    return super.start();
  }
}

/// A run of the shipped everyday pack, whose first sentence is 1.2 s.
class _Rig {
  _Rig(
    this.prefs, {
    List<Object>? marks,
    bool slowFirst = true,
    Set<String> voices = const {'es'},
    FakeTranslator? translator,
    MemoryStore? store,
  }) : translator = translator ?? (FakeTranslator()..models.add('es')) {
    final pack = bundledPack('everyday');
    final book = ReviewBook(prefs, mastery: mastery);
    book.load([pack]);
    final models = MeaningModels(
      translator: this.translator,
      hasVoice: (language) async => voices.contains(language),
    );
    engine = SessionEngine(
      pack: pack,
      player: _Player(events),
      speaker: _Speaker(events),
      store: store ?? MemoryStore(),
      practice: book,
      meanings: SavedMeanings(prefs, 'es', models),
      slowFirst: slowFirst,
      scoring: marks == null
          ? null
          : Scoring(
              recorder: _Recorder(events),
              scorer: ScriptedScorer(marks),
              mastery: mastery,
            ),
    );
    engine.states.listen((s) {
      states.add(s);
      final step = [
        s.phase.name,
        if (s.slow) 'slowly',
        if (s.warmUp) 'warm-up',
      ].join(' ');
      if (steps.isEmpty || steps.last != step) steps.add(step);
    });
  }

  final SharedPreferences prefs;
  final FakeTranslator translator;
  final mastery = MemoryMastery();
  final events = <String>[];
  final states = <SessionState>[];
  final steps = <String>[];
  late final SessionEngine engine;

  /// What was done with sentence [id], in order.
  List<String> plays(String id) => [
    for (final e in events)
      if (e.startsWith('play $id ')) e.substring('play $id at '.length),
  ];

  int count(String event) => events.where((e) => e == event).length;
}

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  test('a new sentence: cue, meaning, slow play, unscored turn, then the '
      'scored round', () {
    fakeAsync((async) {
      final r = _Rig(prefs, marks: [goodAttempt]);
      r.engine.start();
      async.elapse(const Duration(seconds: 20));

      expect(r.events.take(7), [
        'say Starting. Sentence 1 of 40. Scoring is on.',
        'say New sentence.',
        'say in es: es: Good morning.',
        'play s001 at 0.75',
        'play s001 at 1.0',
        'record',
        // English again, with no language asked for.
        'say Score 85. Passed. Sentence 2.',
      ]);
      expect(r.steps.take(7), [
        'listen',
        'meaning',
        'listen slowly',
        'yourTurn warm-up',
        'listen',
        'yourTurn',
        'checking',
      ]);
    });
  });

  test('a new sentence is introduced once, in this session and the next', () {
    fakeAsync((async) {
      final store = MemoryStore();
      final r = _Rig(prefs, store: store);
      r.engine.start();
      // Past the introduction and one full play.
      async.elapse(const Duration(seconds: 16));
      r.engine.next();
      async.elapse(const Duration(seconds: 3));
      r.engine.back();
      async.elapse(const Duration(seconds: 6));

      expect(r.plays('s001'), ['0.75', '1.0', '1.0']);
      r.engine.stop();
      async.flushMicrotasks();

      store.indexes.clear();
      final again = _Rig(prefs, store: store);
      again.engine.start();
      async.elapse(const Duration(seconds: 4));

      expect(again.plays('s001'), ['1.0']);
      expect(again.count('say New sentence.'), 0);
      // The saved meaning still shows, without being said or made again.
      expect(again.engine.state.meaning, 'es: Good morning.');
      expect(again.count('say in es: es: Good morning.'), 0);
      expect(again.translator.translated, isEmpty);
    });
  });

  test('an introduction cut short by pause starts over', () {
    fakeAsync((async) {
      final r = _Rig(prefs);
      r.engine.start();
      // In the slow play.
      async.elapse(const Duration(seconds: 7));
      r.engine.pause();
      async.elapse(const Duration(seconds: 1));
      r.engine.resume();
      async.elapse(const Duration(seconds: 12));

      expect(r.count('say New sentence.'), 2);
      expect(r.plays('s001').take(3), ['0.75', '0.75', '1.0']);
    });
  });

  test('without a model the meaning is skipped, said once, and the download '
      'asked for once', () {
    fakeAsync((async) {
      // No Wi-Fi: the download stays pending.
      final translator = FakeTranslator()..downloadGate = Completer<void>();
      final r = _Rig(prefs, translator: translator);
      r.engine.start();
      async.elapse(const Duration(seconds: 16));
      r.engine.next();
      async.elapse(const Duration(seconds: 16));

      expect(
        r.count('say No Spanish meanings yet. The download needs Wi-Fi.'),
        1,
      );
      expect(r.count('say New sentence.'), 2);
      expect(r.plays('s002').take(2), ['0.75', '1.0']);
      expect(r.engine.state.meaning, isNull);
      expect(translator.downloads, ['es']);
      expect(translator.translated, isEmpty);
    });
  });

  test('without a voice the meaning is shown, not spoken, said once', () {
    fakeAsync((async) {
      final r = _Rig(prefs, voices: const {});
      r.engine.start();
      async.elapse(const Duration(seconds: 16));

      expect(r.engine.state.meaning, 'es: Good morning.');
      r.engine.next();
      async.elapse(const Duration(seconds: 16));

      expect(r.events.where((e) => e.startsWith('say in ')), isEmpty);
      expect(
        r.count(
          'say This phone has no Spanish voice, so meanings are only on the '
          'screen.',
        ),
        1,
      );
    });
  });

  test('with slow first off a new sentence goes from its meaning to the '
      'normal round', () {
    fakeAsync((async) {
      final r = _Rig(prefs, slowFirst: false);
      r.engine.start();
      async.elapse(const Duration(seconds: 7));

      expect(r.events.skip(1), [
        'say New sentence.',
        'say in es: es: Good morning.',
        'play s001 at 1.0',
      ]);
      expect(r.steps, isNot(contains('yourTurn warm-up')));
    });
  });

  test('two misses in a row bring the slow play back once', () {
    fakeAsync((async) {
      final r = _Rig(
        prefs,
        marks: [
          weakAttempt,
          weakAttempt,
          weakAttempt,
          weakAttempt,
          goodAttempt,
        ],
      );
      r.engine.start();
      async.elapse(const Duration(minutes: 1));

      // The introduction, the first try and the second, then slow once more
      // before the third; the later misses bring no further slow play.
      expect(r.plays('s001'), [
        '0.75',
        '1.0',
        '1.0',
        '0.75',
        '1.0',
        '1.0',
        '1.0',
      ]);
    });
  });

  test('a translator that never answers holds the session up for 5 s only', () {
    fakeAsync((async) {
      final translator = FakeTranslator()
        ..models.add('es')
        ..translateGate = Completer<void>();
      final r = _Rig(prefs, translator: translator);
      r.engine.start();
      // Two cues of 2 s, then the wait.
      async.elapse(const Duration(milliseconds: 8900));
      expect(r.plays('s001'), isEmpty);
      async.elapse(const Duration(seconds: 3));

      expect(r.plays('s001'), ['0.75']);
    });
  });
}
