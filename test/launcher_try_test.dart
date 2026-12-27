// Intent (the task "Play your own try back to you"): "A third practice mode,
// Hear yourself, needs no key: each try is played back". Chosen in the app, a
// session started either way records the turn, asks where sound goes and plays
// the take. The launcher runs as in the app, over stand-ins for the phone's
// plugins.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:screenless_shadowing/audio/session_launcher.dart';
import 'package:screenless_shadowing/pack/pack.dart';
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

/// A voice saying "Coach, back", recorded as a take is.
final _take = File('test/fixtures/voice/coach_back__david_r0.wav')
    .readAsBytesSync();

/// The record plugin's phone side: a turn is loud for half a second and then
/// quiet, and leaves [_take] in the file it was given.
void _microphone() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  String? path;
  var recording = false;
  var levels = 0;
  answerChannel('com.llfbandit.record/messages', (call) {
    final args = call.arguments as Map;
    switch (call.method) {
      case 'create':
        for (final events in ['events', 'eventsRecord']) {
          messenger.setMockStreamHandler(
            EventChannel('com.llfbandit.record/$events/${args['recorderId']}'),
            MockStreamHandler.inline(onListen: (_, _) {}),
          );
        }
      case 'hasPermission':
        return true;
      case 'start':
        path = args['path'] as String;
        File(path!).writeAsBytesSync(_take);
        recording = true;
        levels = 0;
      case 'isRecording':
        return recording;
      case 'getAmplitude':
        final level = levels++ < 5 ? -12.0 : -60.0;
        return {'current': level, 'max': level};
      case 'stop':
        recording = false;
        return path;
      case 'cancel':
        recording = false;
    }
    return null;
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The launcher, its player and its recorder live as long as the app, so the
  // stand-in for the phone's folders does too.
  late Directory dir;
  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('launcher');
    PathProviderPlatform.instance = _Folders(dir.path);
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  for (final (name, start) in <(String, Future<void> Function(Pack))>[
    ('a pack', (p) => SessionLauncher.instance.start(p)),
    (
      'Today',
      (p) =>
          SessionLauncher.instance.startToday([p], const Duration(minutes: 5)),
    ),
  ]) {
    test('with Hear yourself chosen, practising $name plays the take '
        'back', () async {
      SharedPreferences.setMockInitialValues({
        'practice.mode': 'hearYourself',
        // Without it a new sentence opens with a turn that is not recorded.
        'meaning.slowFirst': false,
      });
      var asked = 0;
      answerAudioFocus();
      _microphone();
      answerChannel('app.shadowing/device', (call) {
        asked++;
        return false;
      });
      answerChannel('flutter_tts', (_) => 1);
      answerChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
        (_) => null,
      );
      answerChannel('com.ryanheise.audio_service.client.methods', (_) => null);
      answerChannel('com.ryanheise.audio_service.handler.methods', (_) => null);
      final phone = PhonePlayer()..playsThrough = true;
      JustAudioPlatform.instance = phone;

      await start(threeSentencePack());
      final played = await phone.firstTry.future.timeout(
        const Duration(seconds: 20),
      );
      await SessionLauncher.instance.stop();

      expect(played, _take);
      expect(asked, isPositive);
    });
  }
}
