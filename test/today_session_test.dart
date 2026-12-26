// Intent (the task "Add the daily session with spaced review"): a session of a
// set length finishes the sentence in progress when time is up and starts no
// new one; skipped sentences return tomorrow instead of at the end; without
// scoring, Next after a full play counts as a pass and skip does not; the
// mastery gate and pass mark stay, so a sentence due again must be passed
// again; each try goes into the history.
import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/review/history.dart';
import 'package:screenless_shadowing/review/review_book.dart';
import 'package:screenless_shadowing/review/schedule.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

class _MemoryHistory implements PracticeHistory {
  final records = <TryRecord>[];

  @override
  Future<void> add(TryRecord record) async => records.add(record);

  @override
  Future<List<TryRecord>> load() async => records;

  @override
  Future<void> forget(String packId) async =>
      records.removeWhere((r) => r.packId == packId);
}

/// A timed session over the three 3 s sentences. It starts with a 2 s cue, so
/// without scoring the first turn ends 13 s in and later ones every 11 s: a
/// 3 s play and 8 s to repeat it.
class _Rig {
  _Rig(
    this.prefs, {
    Duration length = const Duration(minutes: 10),
    List<Object>? marks,
  }) {
    book = ReviewBook(prefs, mastery: mastery, history: history);
    final pack = threeSentencePack();
    book.load([pack]);
    engine = SessionEngine.timed(
      items: book.ready([pack]).inOrder,
      length: length,
      player: player,
      speaker: speaker,
      store: MemoryStore(),
      scoring: marks == null
          ? null
          : Scoring(
              recorder: FakeRecorder(),
              scorer: ScriptedScorer(marks),
              mastery: mastery,
            ),
      practice: book,
    );
    engine.states.listen((s) => states.add(s));
  }

  final SharedPreferences prefs;
  final player = FakePlayer();
  final speaker = FakeSpeaker();
  final mastery = MemoryMastery();
  final history = _MemoryHistory();
  late final ReviewBook book;
  late final SessionEngine engine;
  final states = <SessionState>[];

  bool get over => states.isNotEmpty && states.last.over;

  ReviewEntry? entry(int i) => book.entry(
    PracticeItem(
      threeSentencePack(),
      threeSentencePack().sentences[i],
    ),
  );
}

void main() {
  late SharedPreferences prefs;

  Future<void> saved([Map<String, Object> values = const {}]) async {
    SharedPreferences.setMockInitialValues(values);
    prefs = await SharedPreferences.getInstance();
  }

  setUp(saved);

  int today() => dayOf(clock.now());

  test('when time is up the turn in progress ends, then the session', () {
    fakeAsync((async) {
      final r = _Rig(prefs, length: const Duration(seconds: 15));
      r.engine.start();
      async.elapse(const Duration(milliseconds: 23800));
      expect(r.over, isFalse);
      expect(r.engine.playing, isTrue);

      async.elapse(const Duration(milliseconds: 500));

      expect(r.over, isTrue);
      expect(r.engine.playing, isFalse);
      expect(r.player.plays, ['s1', 's1']);
      expect(r.history.records.map((t) => t.sentenceId), ['s1', 's1']);
    });
  });

  test('after time is up no new sentence starts and no command restarts it', () {
    fakeAsync((async) {
      final r = _Rig(prefs, length: const Duration(seconds: 15));
      r.engine.start();
      async.elapse(const Duration(seconds: 17));

      r.engine.next();
      async.elapse(const Duration(seconds: 5));
      expect(r.over, isTrue);
      r.engine.repeat();
      r.engine.resume();
      async.elapse(const Duration(seconds: 20));

      expect(r.player.plays, ['s1', 's1']);
      expect(r.engine.summary.passed, 1);
    });
  });

  test('a pause does not use up the session', () {
    fakeAsync((async) {
      final r = _Rig(prefs, length: const Duration(seconds: 20));
      r.engine.start();
      async.elapse(const Duration(seconds: 4));
      r.engine.pause();
      async.elapse(const Duration(minutes: 30));
      r.engine.resume();
      // 4 s were played, so 16 s remain: the second 11 s turn from here is the
      // last.
      async.elapse(const Duration(seconds: 12));
      expect(r.over, isFalse);
      async.elapse(const Duration(seconds: 11));

      expect(r.over, isTrue);
    });
  });

  test('without scoring, next after a full play passes, an early next does '
      'not, and a skip waits for tomorrow', () {
    fakeAsync((async) {
      final r = _Rig(prefs);
      r.engine.start();
      async.elapse(const Duration(seconds: 6));
      r.engine.next();
      // Sentence 2 has not played to its end.
      async.elapse(const Duration(seconds: 3));
      r.engine.next();
      // Skipped while it plays.
      async.elapse(const Duration(seconds: 3));
      r.engine.skip();
      async.elapse(const Duration(seconds: 10));

      expect(r.entry(0)!.due, today() + 1);
      expect(r.mastery.saved['three'], {'s1': Mastery.mastered});
      expect(r.entry(1), isNull);
      expect(r.entry(2)!.due, today() + 1);
      // The skipped sentence does not come round again at the end.
      expect(r.over, isTrue);
      expect(r.player.plays, ['s1', 's2', 's3']);
      expect(r.engine.summary.passed, 1);
      expect(r.engine.summary.backTomorrow, 2);
    });
  });

  test('a sentence due again must be passed again, and a third try brings it '
      'back tomorrow', () async {
    // Passed twice before and due today, with a week to wait after that.
    final due = dayOf(DateTime.now());
    await saved({'review.three': '{"s1":[2,$due,0,0,0]}'});
    fakeAsync((async) {
      final r = _Rig(prefs, marks: [weakAttempt, weakAttempt, goodAttempt]);
      r.mastery.saved['three'] = {'s1': Mastery.mastered};
      r.engine.start();
      async.elapse(const Duration(seconds: 3));
      r.engine.next();
      async.elapse(const Duration(seconds: 1));
      expect(
        r.speaker.spoken.last,
        'Not mastered yet. Press next again to skip.',
      );

      async.elapse(const Duration(minutes: 2));

      expect(
        [
          for (final t in r.history.records)
            (t.sentenceId, t.pronunciation),
        ],
        [('s1', 48), ('s1', 48), ('s1', 80), ('s2', 80), ('s3', 80)],
      );
      expect(r.entry(0)!.step, 1);
      expect(r.entry(0)!.due, today() + 1);
      expect(r.over, isTrue);
      expect(r.engine.summary.passed, 3);
    });
  });

  test('a miss when time is up is the last turn, and the try is still heard '
      'against the original', () {
    fakeAsync((async) {
      final r = _Rig(
        prefs,
        length: const Duration(seconds: 5),
        marks: [weakAttempt],
      );
      r.engine.start();
      async.elapse(const Duration(seconds: 20));

      expect(r.speaker.spoken.last, 'Score 62. Work on pronunciation. You said:');
      expect(r.player.plays, ['s1', FakePlayer.tryPlay, 's1']);
      expect(r.over, isTrue);
      // Not passed, so it is still ready today.
      expect(r.entry(0)!.due, today());
      expect(r.engine.summary.backTomorrow, 0);
    });
  });

  test('the last sentence passed ends the session after its score', () {
    fakeAsync((async) {
      final r = _Rig(prefs, marks: [goodAttempt]);
      r.engine.start();
      async.elapse(const Duration(minutes: 1));

      expect(r.speaker.spoken.last, 'Score 85. Passed.');
      expect(r.over, isTrue);
      expect(r.player.plays, ['s1', 's2', 's3']);
    });
  });

  test('a sentence is shown as new until a later session', () {
    fakeAsync((async) {
      final r = _Rig(prefs);
      r.engine.start();
      async.elapse(const Duration(seconds: 20));
      expect(r.engine.state.isNew, isTrue);
      r.engine.stop();
      async.flushMicrotasks();

      final again = _Rig(prefs);
      again.engine.start();
      async.elapse(const Duration(seconds: 3));

      expect(again.engine.current.id, 's1');
      expect(again.engine.state.isNew, isFalse);
    });
  });
}
