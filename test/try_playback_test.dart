// Intent (the task "Play your own try back to you"): the last try "is held in
// memory, or in one cache file deleted right after playing", and "a command
// during playback stops it at once". The app's clip player runs over a
// stand-in for the phone's audio player and a real folder.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:screenless_shadowing/audio/adapters.dart';

import 'support/phone_player.dart';

/// Lets the player's own streams and the folder catch up.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

/// A voice saying "Coach, back", recorded as a take is.
final _take = File(
  'test/fixtures/voice/coach_back__david_r0.wav',
).readAsBytesSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PhonePlayer phone;
  late Directory dir;
  late JustAudioClipPlayer player;

  List<String> files() => [for (final f in dir.listSync()) f.path];

  setUp(() {
    answerAudioFocus();
    phone = PhonePlayer();
    JustAudioPlatform.instance = phone;
    dir = Directory.systemTemp.createTempSync('try');
    addTearDown(() => dir.deleteSync(recursive: true));
    player = JustAudioClipPlayer(tempDir: dir);
  });

  test('the take plays to its end and no file of it is left', () async {
    final playing = player.playRecording(_take);
    await _settle();
    expect(phone.loaded, [_take]);
    expect(files(), hasLength(1));

    await phone.current!.finish();

    expect(await playing, isTrue);
    expect(files(), isEmpty);
  });

  test('stop ends the playback and deletes the take at once', () async {
    final playing = player.playRecording(_take);
    await _settle();

    await player.stop();

    expect(files(), isEmpty);
    // Well inside the playback's time limit, which would end it regardless.
    expect(await playing.timeout(const Duration(seconds: 1)), isFalse);
  });

  test('a stop before the take is on disk keeps it from being played', () async {
    final playing = player.playRecording(_take);

    await player.stop();

    expect(await playing, isFalse);
    await _settle();
    expect(phone.loaded, isEmpty);
    expect(phone.plays, 0);
    expect(files(), isEmpty);
  });

  test('stop deletes the take even when the playback does not end', () async {
    phone.playOutlivesStop = true;
    final playing = player.playRecording(_take);
    await _settle();
    expect(files(), hasLength(1));

    await player.stop();

    expect(files(), isEmpty);
    expect(await playing, isFalse);
  });

  test('a stop while the take is loading keeps it from being played', () async {
    phone.loadGate = Completer<void>();
    final playing = player.playRecording(_take);
    await _settle();

    await player.stop();
    phone.loadGate!.complete();

    expect(await playing, isFalse);
    await _settle();
    expect(phone.plays, 0);
    expect(files(), isEmpty);
  });

  test('a playback cut short says so and leaves no file', () async {
    final playing = player.playRecording(_take);
    await _settle();

    phone.current!.stopped();

    expect(await playing, isFalse);
    expect(files(), isEmpty);
  });

  test('a take that cannot be loaded throws and leaves no file', () async {
    phone.loadFails = true;

    await expectLater(player.playRecording(_take), throwsA(anything));

    expect(files(), isEmpty);
  });

  test('a start after the app died mid-turn deletes the voice it left', () async {
    var recording = false;
    answerChannel('com.llfbandit.record/messages', (call) {
      final args = call.arguments as Map;
      switch (call.method) {
        case 'create':
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockStreamHandler(
            EventChannel('com.llfbandit.record/events/${args['recorderId']}'),
            MockStreamHandler.inline(onListen: (_, _) {}),
          );
        case 'start':
          File(args['path'] as String).writeAsBytesSync(_take);
          recording = true;
        case 'isRecording':
          return recording;
      }
      return null;
    });
    // Neither ends: the process is gone before either could.
    await MicAttemptRecorder(tempDir: dir).start();
    phone.loadGate = Completer<void>();
    unawaited(player.playRecording(_take));
    await _settle();
    expect(files(), hasLength(2));

    await forgetLeftTries(dir);

    expect(files(), isEmpty);
  });
}
