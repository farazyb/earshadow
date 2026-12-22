import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/session_engine.dart';
import '../pack/pack.dart';
import 'adapters.dart';
import 'queued_speaker.dart';
import 'session_handler.dart';

/// Starts and stops the one practice session the app runs at a time.
class SessionLauncher {
  SessionLauncher._();
  static final instance = SessionLauncher._();

  SessionHandler? _handler;
  final _player = JustAudioClipPlayer();
  /// The one speech engine of the app: session cues and the service's spoken
  /// status share it so their lines queue instead of cutting each other off.
  final speaker = QueuedCueSpeaker(TtsCueSpeaker());

  Future<void> start(Pack pack) async {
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
      speaker: speaker,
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
