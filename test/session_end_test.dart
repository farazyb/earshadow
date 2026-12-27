// Intent (the captain's "i am going to work ... impeliment the a drfat for
// final version", and the fault found on that draft): every way a session ends
// removes the notification and ends the foreground service, after the spoken
// result has been said whole. The launcher runs as in the app, over stand-ins
// for the phone's plugins.
import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
import 'package:audio_service_platform_interface/method_channel_audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:screenless_shadowing/audio/session_control.dart';
import 'package:screenless_shadowing/audio/session_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';
import 'support/phone_player.dart';

class _Folders extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Folders(this.path);

  final String path;

  @override
  Future<String?> getTemporaryPath() async => path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

Future<void> _until(bool Function() met) async {
  for (var i = 0; i < 500 && !met(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

const _timeOut = 'the time running out';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('session_end');
    PathProviderPlatform.instance = _Folders(dir.path);
    // Off Android the plugin would hear nothing from the phone.
    AudioServicePlatform.instance = MethodChannelAudioService();
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  final ways = <String, Future<void> Function()>{
    'the Stop button': () => SessionLauncher.instance.stop(),
    // As Android reports it.
    'a swiped notification': () async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            'com.ryanheise.audio_service.handler.methods',
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('onNotificationDeleted', <String, Object?>{}),
            ),
            (_) {},
          );
    },
    _timeOut: () async {},
  };
  for (final MapEntry(key: way, value: end) in ways.entries) {
    test('$way ends the service after the result has been said', () async {
      SharedPreferences.setMockInitialValues({'meaning.slowFirst': false});
      final events = <String>[];
      final result = Completer<void>();
      answerAudioFocus();
      answerChannel('com.llfbandit.record/messages', (call) {
        return call.method == 'hasPermission' ? true : null;
      });
      answerChannel('app.shadowing/device', (call) {
        if (call.method == 'endService') events.add('service ended');
        return false;
      });
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const tts = MethodChannel('flutter_tts');
      messenger.setMockMethodCallHandler(tts, (call) async {
        final text = '${call.arguments}';
        if (call.method == 'speak' && text.contains('Session done')) {
          await result.future;
          events.add('result said');
        }
        return 1;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(tts, null));
      answerChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
        (_) => null,
      );
      answerChannel('com.ryanheise.audio_service.client.methods', (_) => null);
      answerChannel('com.ryanheise.audio_service.handler.methods', (_) => null);
      JustAudioPlatform.instance = PhonePlayer()..playsThrough = true;

      await SessionLauncher.instance.startToday([
        threeSentencePack(),
      ], way == _timeOut ? Duration.zero : const Duration(minutes: 5));
      final ending = end();
      await _until(
        () => SessionLauncher.instance.status.value is SessionEnded,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(events, isEmpty, reason: 'still saying the result');
      result.complete();
      await ending;
      await _until(() => events.length >= 2);

      expect(events, ['result said', 'service ended']);
      SessionLauncher.instance.dismiss();
    });
  }
}
