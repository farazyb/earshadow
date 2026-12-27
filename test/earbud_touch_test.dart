// Intent (the task "Bring the tried Earshadow draft into the main version"):
// "ignore an earbud touch while the earbud is put back in". In the phone trial
// that touch arrived 3 s after the earbuds reconnected and restarted the
// sentence.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/audio/session_handler.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';

import 'support/fakes.dart';

/// A session on a phone whose earbuds come and go.
class _Rig {
  _Rig({required this.earbuds}) {
    final handler = this.handler = SessionHandler(
      earbudsConnected: () async => earbuds,
      outputChanges: () => _changes.stream,
    );
    final engine = SessionEngine(
      pack: threeSentencePack(),
      player: player,
      speaker: FakeSpeaker(),
      store: MemoryStore(),
    );
    handler.attach(engine).then((_) => engine.start());
  }

  bool earbuds;
  final _changes = StreamController<void>.broadcast();
  final player = FakePlayer();
  late final SessionHandler handler;

  /// Android reports an output appearing or going.
  void change(FakeAsync async, {required bool earbuds}) {
    this.earbuds = earbuds;
    _changes.add(null);
    async.flushMicrotasks();
  }

  /// Whether a touch now restarts the sentence: the clip is played again
  /// within a second.
  bool touchRestarts(FakeAsync async) {
    final before = player.plays.length;
    handler.click();
    async.elapse(const Duration(seconds: 1));
    return player.plays.length > before;
  }
}

/// Into the sentence's first play, after the spoken start.
const _playing = Duration(milliseconds: 2500);

void main() {
  test('the touch of putting earbuds back in does nothing, and a later touch '
      'repeats', () {
    fakeAsync((async) {
      final r = _Rig(earbuds: true);
      async.elapse(_playing);

      r.change(async, earbuds: false);
      r.change(async, earbuds: true);
      // The second of the trial's two Bluetooth links comes up.
      async.elapse(const Duration(milliseconds: 1500));
      r.change(async, earbuds: true);
      async.elapse(const Duration(milliseconds: 1300));
      expect(r.touchRestarts(async), isFalse);

      async.elapse(const Duration(seconds: 3));
      expect(r.touchRestarts(async), isTrue);
    });
  });

  test('earbuds already in when the session starts answer at once', () {
    fakeAsync((async) {
      final r = _Rig(earbuds: true);
      async.elapse(_playing);

      r.change(async, earbuds: true);

      expect(r.touchRestarts(async), isTrue);
    });
  });
}
