import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/ports.dart';
import '../engine/session_engine.dart';
import '../pack/pack.dart';
import '../scoring/openrouter_scorer.dart';
import '../scoring/scoring_settings.dart';
import 'adapters.dart';
import 'queued_speaker.dart';
import 'session_handler.dart';
import '../voice/session_start.dart';
import 'voice_listener.dart';

/// The microphone permission is missing, so no session can start: the
/// service's manifest declares the microphone type, and Android 14 and newer
/// refuse to raise a foreground service of that type without the permission.
/// The app asks for it on every Android version.
class MicrophoneDenied implements Exception {
  const MicrophoneDenied();

  @override
  String toString() => 'The microphone permission is needed. '
      'Allow it for this app in the phone settings, then start again.';
}

/// Starts and stops the one practice session the app runs at a time.
class SessionLauncher {
  SessionLauncher._();
  static final instance = SessionLauncher._();

  SessionHandler? _handler;
  final _player = JustAudioClipPlayer();

  /// Shared by every session: each [AudioRecorder] holds a native recorder
  /// until it is disposed.
  final _microphone = AudioRecorder();
  /// The one speech engine of the app: session cues and the service's spoken
  /// status share it so their lines queue instead of cutting each other off.
  final speaker = QueuedCueSpeaker(TtsCueSpeaker());

  /// Starts a session and says why voice control is off, if it is.
  Future<SessionStart> start(Pack pack) async {
    final prefs = await SharedPreferences.getInstance();
    // Asked before the service starts: see [MicrophoneDenied].
    if (!await _microphone.hasPermission()) {
      throw const MicrophoneDenied();
    }
    final settings = await ScoringSettings.load(
      prefs,
      SecureKeyStore(),
      importFile: await ScoringSettings.debugKeyImportFile(),
    );
    final recorder = MicAttemptRecorder(
      recorder: _microphone,
      phoneMic: settings.phoneMic,
    );
    _handler ??= await AudioService.init(
      builder: SessionHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId:
            'app.shadowing.screenless_shadowing.session',
        androidNotificationChannelName: 'Shadowing session',
        androidStopForegroundOnPause: false,
      ),
    );
    final engine = SessionEngine(
      pack: pack,
      player: _player,
      speaker: speaker,
      store: PrefsProgressStore(prefs),
      scoring: settings.active
          ? Scoring(
              recorder: recorder,
              scorer: OpenRouterScorer(
                apiKey: settings.key,
                model: settings.model ?? OpenRouterScorer.defaultModel,
                baseUrl: settings.baseUrl ?? 'https://openrouter.ai/api/v1',
              ),
              mastery: PrefsMasteryStore(prefs),
              passScore: settings.passScore,
            )
          : null,
      log: (m) => debugPrint('[session] $m'),
    );
    final listener = SherpaCommandListener(
      log: (m) => debugPrint('[voice] $m'),
    );
    final micAllowed = await listener.askPermission();
    await _handler!.attach(engine);
    await engine.start();
    // audio_service starts its service with the microphone type, which Android
    // refuses without the permission: the session then cannot be relied on
    // once the screen is off, so the earbud button is not promised either.
    if (!micAllowed) {
      await listener.stop();
      return const SessionStart(
        voiceProblem:
            'Voice commands are off, and a session may stop when the '
            'screen turns off. Allow the microphone for this app in Android '
            'settings.',
        screenOffSafe: false,
      );
    }
    return SessionStart(voiceProblem: await _handler!.listenTo(listener));
  }

  /// Carries on a session that is paused; false when none is running.
  Future<bool> resume() async {
    final handler = _handler;
    if (handler == null || !handler.hasSession) return false;
    await handler.play();
    return true;
  }

  Future<void> stop() async {
    await _handler?.stop();
  }
}
