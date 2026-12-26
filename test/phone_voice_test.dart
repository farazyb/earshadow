// Intent (approved plan, "My sentences"): a clip that fails is reported, not
// waited for. flutter_tts never answers a synthesis that failed and takes no
// other one until it is stopped.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/audio/adapters.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_tts');

  testWidgets('a synthesis error from the engine fails the clip and stops it', (
    tester,
  ) async {
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call.method);
      // As the plugin does on an engine error: no answer to the call.
      if (call.method == 'synthesizeToFile') return Completer<Object?>().future;
      return Future.value(1);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Object? failed;
    unawaited(
      TtsCueSpeaker()
          .writeToFile('See you soon.', '/clips/001.wav')
          .catchError((Object e) => failed = e),
    );
    await tester.pump();
    expect(calls, contains('synthesizeToFile'));
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('synth.onError', 'Error from TextToSpeech (synth) - -4'),
      ),
      (_) {},
    );
    await tester.pump();

    expect('$failed', contains('Error from TextToSpeech'));
    expect(calls.last, 'stop');
  });
}
