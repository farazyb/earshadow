import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/session_engine.dart';
import '../pack/pack.dart';
import 'adapters.dart';
import 'session_handler.dart';

/// Starts and stops the one practice session the app runs at a time.
class SessionLauncher {
  SessionLauncher._();
  static final instance = SessionLauncher._();

  SessionHandler? _handler;
  final _player = JustAudioClipPlayer();
  final _speaker = TtsCueSpeaker();

  Future<void> start(Pack pack) async {
    // Without this grant Android hides the lock-screen media controls.
    await Permission.notification.request();
    final prefs = await SharedPreferences.getInstance();
    _handler ??= await AudioService.init(
      builder: SessionHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'app.shadowing.screenless_shadowing.session',
        androidNotificationChannelName: 'Shadowing session',
        androidStopForegroundOnPause: false,
      ),
    );
    final engine = SessionEngine(
      pack: pack,
      player: _player,
      speaker: _speaker,
      store: PrefsProgressStore(prefs),
      log: (m) => debugPrint('[session] $m'),
    );
    await _handler!.attach(engine);
    await engine.start();
  }

  Future<void> stop() async {
    await _handler?.stop();
  }
}
