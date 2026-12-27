// Bug: with Bluetooth earbuds, pausing or stopping after a finished take left
// the earbuds in call mode. The record package's Android side keeps the call
// link up after stop and drops it on cancel, so the adapter has to send that
// cancel even when no take is running.
//
// Intent (the task "Bring the tried Earshadow draft into the main version"):
// the played-back try sounded like a phone call; make it clearer. The take is
// asked of the microphone at 48 kHz.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/audio/adapters.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cancel reaches the recorder after the take has already ended', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('com.llfbandit.record/messages');
    final dir = Directory.systemTemp.createTempSync('attempt');
    addTearDown(() => dir.deleteSync(recursive: true));
    final calls = <String>[];
    final rates = <Object?>[];
    var recording = false;
    String? path;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      final args = call.arguments as Map;
      switch (call.method) {
        case 'create':
          messenger.setMockStreamHandler(
            EventChannel('com.llfbandit.record/events/${args['recorderId']}'),
            MockStreamHandler.inline(onListen: (_, _) {}),
          );
        case 'start':
          path = args['path'] as String;
          rates.add(args['sampleRate']);
          File('test/fixtures/gettysburg_001.wav').copySync(path!);
          recording = true;
        case 'stop':
          recording = false;
          return path;
        case 'isRecording':
          return recording;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final recorder = MicAttemptRecorder(tempDir: dir);
    await recorder.start();
    await recorder.stop();
    await recorder.cancel();

    expect(calls.where((c) => c == 'start' || c == 'stop' || c == 'cancel'), [
      'start',
      'stop',
      'cancel',
    ]);
    expect(rates, [48000]);
  });
}
