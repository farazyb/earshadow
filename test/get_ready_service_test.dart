// Intent (the captain's "i am going to work ... impeliment the a drfat for
// final version", and the fault found on that draft): a learner who presses
// Start and locks the phone during the Get ready count still gets their
// session. Android refuses a microphone service once the screen is off, so the
// service goes to the foreground while Get ready shows, stays there into the
// session, and ends when no session follows. The launcher runs as in the app,
// over stand-ins for the phone's plugins.
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
import 'package:audio_service_platform_interface/method_channel_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('get_ready');
    PathProviderPlatform.instance = _Folders(dir.path);
    // Off Android the plugin would hear nothing from the phone.
    AudioServicePlatform.instance = MethodChannelAudioService();
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  /// The playing flags the service was told, and its end.
  late List<Object> service;
  var microphoneAllowed = true;

  setUp(() {
    service = [];
    microphoneAllowed = true;
    SharedPreferences.setMockInitialValues({'meaning.slowFirst': false});
    answerAudioFocus();
    answerChannel('com.llfbandit.record/messages', (call) {
      return call.method == 'hasPermission' ? microphoneAllowed : null;
    });
    answerChannel('app.shadowing/device', (call) {
      if (call.method == 'endService') service.add('ended');
      return false;
    });
    answerChannel('flutter_tts', (_) => 1);
    answerChannel('plugins.it_nomads.com/flutter_secure_storage', (_) => null);
    answerChannel('com.ryanheise.audio_service.client.methods', (_) => null);
    answerChannel('com.ryanheise.audio_service.handler.methods', (call) {
      if (call.method == 'setState') {
        service.add((call.arguments as Map)['state']['playing'] as bool);
      }
      return null;
    });
    JustAudioPlatform.instance = PhonePlayer();
  });

  Future<void> told() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  test('the service held at Get ready plays on into the session', () async {
    await SessionLauncher.instance.holdService();
    await told();
    expect(service.last, true);
    final held = service.length - 1;

    await SessionLauncher.instance.startToday([
      threeSentencePack(),
    ], const Duration(minutes: 5));
    await told();

    expect(service.skip(held), everyElement(true));
    await SessionLauncher.instance.stop();
    SessionLauncher.instance.dismiss();
  });

  test('a held service ends when no session follows', () async {
    await SessionLauncher.instance.holdService();
    await SessionLauncher.instance.releaseService();
    await told();

    expect(service, contains('ended'));
    expect(service.whereType<bool>().last, false);
  });

  test('without the microphone permission nothing is held', () async {
    microphoneAllowed = false;

    await SessionLauncher.instance.holdService();
    await told();

    expect(service, isEmpty);
  });
}
