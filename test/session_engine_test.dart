// Intents: "keeps one sentence looping until told otherwise", "moves repeat,
// next and back", "speaks short cues" and "saves progress on the phone". Also guards the
// bug where an interrupted clip replayed through the phone speaker. The gap
// after a play follows the approved plan: "Without scoring, the gap is the
// larger of 5 s and twice the clip plus 2 s."
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/pack/pack.dart';

import 'support/fakes.dart';

class _Rig {
  _Rig([Pack? pack]) {
    engine = SessionEngine(
      pack: pack ?? threeSentencePack(),
      player: player,
      speaker: speaker,
      store: store,
    );
  }

  final player = FakePlayer();
  final speaker = FakeSpeaker();
  final store = MemoryStore();
  late final SessionEngine engine;
}

void main() {
  test('start cues the sentence, then loops it with a gap between plays', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      // 2 s cue, 3 s clip, 8 s gap (twice the clip plus 2 s).
      async.elapse(const Duration(milliseconds: 12900));
      expect(r.player.plays, ['s1']);
      async.elapse(const Duration(milliseconds: 3200));

      expect(r.speaker.spoken, ['Starting. Sentence 1 of 3.']);
      expect(r.player.plays, ['s1', 's1']);
      expect(r.engine.state.loops, 2);
    });
  });

  test('a very short sentence still gets 5 s to be said', () {
    fakeAsync((async) {
      // "Good morning.", 1.221 s.
      final r = _Rig(bundledPack('everyday'));
      r.engine.start();
      async.elapse(const Duration(milliseconds: 2000 + 1221 + 4900));
      expect(r.player.plays, ['s001']);
      async.elapse(const Duration(milliseconds: 200));

      expect(r.player.plays, ['s001', 's001']);
    });
  });

  test('next moves on, cues the number and saves progress', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.engine.next();
      async.elapse(const Duration(seconds: 6));

      expect(r.speaker.spoken, ['Starting. Sentence 1 of 3.', 'Sentence 2.']);
      expect(r.player.plays, ['s1', 's2']);
      expect(r.store.indexes['three'], 1);
      expect(r.store.lastPack, 'three');
    });
  });

  test('back returns one sentence, and stays put at the first', () {
    fakeAsync((async) {
      final r = _Rig();
      r.store.indexes['three'] = 1;
      r.engine.start();
      async.elapse(const Duration(seconds: 6));

      r.engine.back();
      async.elapse(const Duration(seconds: 6));
      expect(r.engine.index, 0);
      expect(r.store.indexes['three'], 0);

      r.engine.back();
      async.elapse(const Duration(seconds: 6));
      expect(r.engine.index, 0);
      expect(r.speaker.spoken.last, 'First sentence.');
    });
  });

  test('next at the last sentence says so and keeps looping it', () {
    fakeAsync((async) {
      final r = _Rig();
      r.store.indexes['three'] = 2;
      r.engine.start();
      async.elapse(const Duration(seconds: 6));

      r.engine.next();
      async.elapse(const Duration(seconds: 6));

      expect(r.engine.index, 2);
      expect(r.speaker.spoken.last, 'Last sentence.');
      expect(r.player.plays.last, 's3');
    });
  });

  test('start resumes at the saved sentence', () {
    fakeAsync((async) {
      final r = _Rig();
      r.store.indexes['three'] = 2;
      r.engine.start();
      async.elapse(const Duration(seconds: 6));

      expect(r.speaker.spoken, ['Resuming. Sentence 3 of 3.']);
      expect(r.player.plays, ['s3']);
    });
  });

  test('repeat restarts the same sentence at once, without a cue', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 6)); // in the gap after play 1

      r.engine.repeat();
      async.elapse(const Duration(milliseconds: 100));

      expect(r.player.plays, ['s1', 's1']);
      expect(r.speaker.spoken, hasLength(1));
      expect(r.engine.index, 0);
    });
  });

  test('pause silences the loop until resume', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.engine.pause();
      async.elapse(const Duration(minutes: 2));
      expect(r.engine.playing, isFalse);
      expect(r.player.plays, ['s1']);

      r.engine.resume();
      async.elapse(const Duration(seconds: 4));
      expect(r.player.plays, ['s1', 's1']);
    });
  });

  test('an interrupted clip pauses the session instead of replaying', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.player.interrupt();
      async.elapse(const Duration(minutes: 2));

      expect(r.engine.playing, isFalse);
      expect(r.player.plays, ['s1']);
    });
  });

  // Intent: "moves repeat, next and back": each press of next counts, even one
  // that lands before the last has taken effect.
  test('two presses of next at once move two sentences', () {
    fakeAsync((async) {
      final r = _Rig();
      r.engine.start();
      async.elapse(const Duration(seconds: 3));

      r.engine.next();
      r.engine.next();
      async.elapse(const Duration(seconds: 3));

      expect(r.engine.index, 2);
      expect(r.speaker.spoken.last, 'Sentence 3.');
    });
  });
}
