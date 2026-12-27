// Intent (the task "Play your own try back to you"): "the voice listener must
// not act on commands heard in the played-back try", and "a command during
// playback stops it at once". Through a loudspeaker the microphone hears the
// try; in earbuds it does not.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/audio/session_handler.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/voice/voice_command.dart';

import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

/// A Hear yourself session on a phone that answers [earbuds] when asked about
/// its output. The first try plays from 8.8 to 10.8 s, then the clip again.
class _Rig {
  _Rig(Future<bool?> Function() earbuds, {Completer<void>? listenerStarts})
    : listener = FakeListener(startGate: listenerStarts) {
    handler = SessionHandler(earbudsConnected: earbuds);
    engine = SessionEngine(
      pack: threeSentencePack(),
      player: player,
      speaker: FakeSpeaker(),
      store: MemoryStore(),
      hearYourself: FakeRecorder(),
      ears: handler,
    );
    // In the launcher's order: a listener asked for before the session is
    // attached is never heard.
    handler.attach(engine).then((_) {
      engine.start();
      handler.listenTo(listener);
    });
  }

  final player = FakePlayer();
  final FakeListener listener;
  late final SessionHandler handler;
  late final SessionEngine engine;
}

const _inTheTry = Duration(milliseconds: 9500);
const _afterTheTry = Duration(seconds: 2);

void main() {
  for (final (phone, earbuds) in <(String, Future<bool?> Function())>[
    ('playing through its loudspeaker', () async => false),
    ('that cannot say where sound goes', () async => null),
    ('that never answers', () => Completer<bool?>().future),
  ]) {
    test('on a phone $phone, nothing heard during the try is a command, and '
        'the next one after it is', () {
      fakeAsync((async) {
        final r = _Rig(earbuds);
        // A phone that never answers holds the try back for a second.
        async.elapse(_inTheTry + const Duration(milliseconds: 500));
        expect(r.player.plays.last, FakePlayer.tryPlay);

        r.listener.say(VoiceCommand.next);
        async.flushMicrotasks();
        expect(r.engine.index, 0);

        async.elapse(_afterTheTry);
        expect(r.player.plays.last, 's1');
        r.listener.say(VoiceCommand.next);
        async.flushMicrotasks();

        expect(r.engine.index, 1);
      });
    });
  }

  test('with earbuds a command spoken over the try acts at once', () {
    fakeAsync((async) {
      final r = _Rig(() async => true);
      async.elapse(_inTheTry);
      expect(r.player.plays.last, FakePlayer.tryPlay);

      r.listener.say(VoiceCommand.next);
      async.flushMicrotasks();

      expect(r.engine.index, 1);
    });
  });

  test('a try cut short by a press does not leave the listener deaf', () {
    fakeAsync((async) {
      final r = _Rig(() async => false);
      async.elapse(_inTheTry);
      r.handler.pause();
      async.elapse(const Duration(seconds: 1));
      expect(r.engine.playing, isFalse);

      r.listener.say(VoiceCommand.resume);
      async.flushMicrotasks();

      expect(r.engine.playing, isTrue);
    });
  });

  test('voice control that starts while the try plays is deaf to it', () {
    fakeAsync((async) {
      final starts = Completer<void>();
      final r = _Rig(() async => false, listenerStarts: starts);
      async.elapse(_inTheTry);
      starts.complete();
      async.flushMicrotasks();

      r.listener.say(VoiceCommand.next);
      async.flushMicrotasks();

      expect(r.engine.index, 0);
    });
  });
}
