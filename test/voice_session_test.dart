// Intent (the captain's words): "While a session plays with the screen off,
// on-device keyword spotting ... listens for the wake word ... and acts on
// them". A spoken command reaches the running session, a spoken stop ends it
// and turns the microphone off, and a microphone that cannot open leaves the
// session playing without voice control. The app closes after a spoken stop
// because audio_service keeps its microphone-type foreground service until the
// activity is gone (seen on the emulator). Speech the listener noticed and
// could not act on is asked for again, and a listener that hears less than it
// can says so ("the learner can tell when one was not heard").
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/audio/session_handler.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/voice/voice_command.dart';

import 'support/fakes.dart';

SessionEngine _engine([FakeSpeaker? speaker]) => SessionEngine(
      pack: threeSentencePack(),
      player: FakePlayer(),
      speaker: speaker ?? FakeSpeaker(),
      store: MemoryStore(),
    );

void main() {
  // A session's end asks the phone to drop its service.
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a spoken command reaches the running session', () {
    fakeAsync((async) {
      final handler = SessionHandler();
      final engine = _engine();
      final listener = FakeListener();
      handler.attach(engine);
      engine.start();
      handler.listenTo(listener);
      async.elapse(const Duration(seconds: 3));
      expect(listener.listening, isTrue);

      listener.say(VoiceCommand.next);
      async.elapse(const Duration(seconds: 3));

      expect(engine.index, 1);
    });
  });

  // Real time on purpose: SessionHandler.stop with a clip mid-play never
  // finishes under fakeAsync (cause not found), but finishes in real time.
  test('a second spoken stop ends the session, the microphone and the app', () async {
    var appClosed = false;
    var serviceEnded = false;
    final handler = SessionHandler(
      closeApp: () async => appClosed = true,
      endService: () async => serviceEnded = true,
    );
    final engine = _engine();
    final listener = FakeListener();
    await handler.attach(engine);
    await engine.start();
    await handler.listenTo(listener);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    listener.say(VoiceCommand.stop);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(handler.hasSession, isTrue, reason: 'the first stop only pauses');
    expect(appClosed, isFalse);
    listener.say(VoiceCommand.stop);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(listener.listening, isFalse);
    expect(handler.hasSession, isFalse);
    expect(appClosed, isTrue);
    expect(serviceEnded, isTrue);
  });

  test('a spoken stop waits for the farewell, and a new session keeps the app',
      () async {
    var appClosed = false;
    var farewells = 0;
    final handler = SessionHandler(closeApp: () async => appClosed = true);
    handler.onSpokenStop = () async {
      farewells++;
      await handler.detach();
      return false;
    };
    final engine = _engine();
    final listener = FakeListener();
    await handler.attach(engine);
    await engine.start();
    await handler.listenTo(listener);

    listener.say(VoiceCommand.stop);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    listener.say(VoiceCommand.stop);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(farewells, 1);
    expect(handler.hasSession, isFalse);
    expect(appClosed, isFalse);
  });

  // Stop is on the screen while the voice model is still loading.
  test('a session stopped while voice control starts releases the microphone',
      () async {
    final handler = SessionHandler();
    final engine = _engine();
    await handler.attach(engine);
    await engine.start();
    final gate = Completer<void>();
    final listener = FakeListener(startGate: gate);

    final listening = handler.listenTo(listener);
    await handler.stop();
    gate.complete();
    await listening;

    expect(listener.listening, isFalse);
  });

  test('a microphone that cannot open leaves the session playing and says why',
      () async {
    final handler = SessionHandler();
    final engine = _engine();
    await handler.attach(engine);
    await engine.start();

    final listener = FakeListener(failWith: 'Microphone permission was refused');
    final problem = await handler.listenTo(listener);

    expect(problem, contains('Voice commands are off'));
    expect(problem, contains('Microphone permission was refused'));
    expect(problem, isNot(contains('Bad state')));
    expect(listener.stops, 1, reason: 'a failed start must release the spotter');
    expect(engine.playing, isTrue);
    await handler.stop();
  });

  test('speech the listener could not make out is asked for again', () {
    fakeAsync((async) {
      final handler = SessionHandler();
      final speaker = FakeSpeaker();
      final engine = _engine(speaker);
      final listener = FakeListener();
      handler.attach(engine);
      engine.start();
      handler.listenTo(listener);
      async.elapse(const Duration(seconds: 3));

      listener.miss();
      async.elapse(const Duration(seconds: 1));
      expect(speaker.spoken.last, askAgainPrompt);

      listener.miss(hint: true);
      async.elapse(const Duration(seconds: 1));
      expect(speaker.spoken.last, commandsHint);
    });
  });

  test('a listener without its second half says so when it starts', () async {
    final handler = SessionHandler();
    final engine = _engine();
    await handler.attach(engine);
    await engine.start();

    final listener = FakeListener(notice: 'Commands are heard less often.');

    expect(await handler.listenTo(listener), 'Commands are heard less often.');
    expect(listener.listening, isTrue);
    await handler.stop();
  });
}
