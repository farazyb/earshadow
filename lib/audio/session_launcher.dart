import 'dart:async';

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
import 'app_voice.dart';
import 'queued_speaker.dart';
import 'session_control.dart';
import 'session_handler.dart';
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
class SessionLauncher implements SessionControl {
  SessionLauncher._();
  static final instance = SessionLauncher._();

  Future<SessionHandler>? _initing;
  SessionHandler? _handler;
  final _player = JustAudioClipPlayer();

  /// Shared by every session: each [AudioRecorder] holds a native recorder
  /// until it is disposed.
  final _microphone = AudioRecorder();

  /// The app's own sounds, which the listener must not take for the learner.
  static final _appVoice = AppVoice();
  final _tones = AssetCueTones(
    _appVoice,
    log: (m) => debugPrint('[voice] $m'),
  );

  /// The one speech engine of the app: session cues and the service's spoken
  /// status share it so their lines queue instead of cutting each other off.
  final speaker = QueuedCueSpeaker(
    AnnouncedSpeaker(TtsCueSpeaker(), _appVoice),
  );

  final _status = ValueNotifier<SessionStatus>(const NoSession());

  @override
  ValueListenable<SessionStatus> get status => _status;

  SessionEngine? _engine;
  StreamSubscription<SessionState>? _states;
  final _playing = Stopwatch();

  /// Bumped by every start and end, so work left over from an earlier session
  /// can tell that it is no longer wanted.
  int _generation = 0;

  /// Whether the microphone may be used, asking for it when [request] is set.
  Future<bool> microphone({required bool request}) =>
      _microphone.hasPermission(request: request);

  /// Plays one sentence outside a session.
  Future<void> preview(Pack pack, Sentence sentence) async {
    if (_status.value is SessionRunning) return;
    await _player.stop();
    await _player.play(pack, sentence);
  }

  Future<void> stopPreview() async {
    if (_status.value is! SessionRunning) await _player.stop();
  }

  @override
  Future<void> start(Pack pack) async {
    if (_status.value is SessionRunning) return;
    final generation = ++_generation;
    bool stale() => generation != _generation;
    _status.value = SessionRunning(pack);
    try {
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
      final handler = await (_initing ??= AudioService.init(
        builder: SessionHandler.new,
        config: const AudioServiceConfig(
          androidNotificationChannelId:
              'app.shadowing.screenless_shadowing.session',
          androidNotificationChannelName: 'Shadowing session',
          androidStopForegroundOnPause: false,
        ),
      ));
      _handler = handler;
      if (stale()) return;
      await _player.stop();
      // Made once the engine is, which it listens for.
      late final SherpaCommandListener listener;
      final engine = SessionEngine(
        pack: pack,
        player: _player,
        speaker: speaker,
        tones: _tones,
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
                holdsCommand: (wav, sentence) =>
                    listener.holdsCommand(wav, sentence.text),
              )
            : null,
        log: (m) => debugPrint('[session] $m'),
      );
      listener = SherpaCommandListener(
        session: engine,
        appVoice: _appVoice,
        log: (m) => debugPrint('[voice] $m'),
      );
      handler.onSpokenStop = _spokenStop;
      await handler.attach(engine);
      if (stale()) {
        // With a newer session starting, only this engine must go.
        if (_status.value is SessionRunning) {
          await engine.stop();
        } else {
          await handler.stop();
        }
        return;
      }
      _engine = engine;
      _playing
        ..stop()
        ..reset();
      _states = engine.states.listen(
        (state) => _onState(pack, state),
        // The system can stop the handler itself, as when its notification is
        // dismissed.
        onDone: () {
          if (identical(engine, _engine)) _end();
        },
      );
      await engine.start();
      if (stale()) return;
      final problem = await handler.listenTo(listener);
      if (stale() || problem == null) return;
      final running = _status.value;
      if (running is! SessionRunning) return;
      _status.value = SessionRunning(
        pack,
        state: running.state,
        voiceProblem: problem,
      );
      engine.announce(problem);
    } on Object {
      if (!stale()) {
        _end();
        _status.value = const NoSession();
        await _handler?.stop();
      }
      rethrow;
    }
  }

  void _onState(Pack pack, SessionState state) {
    final running = _status.value;
    if (running is! SessionRunning) return;
    state.playing ? _playing.start() : _playing.stop();
    _status.value = SessionRunning(
      pack,
      state: state,
      voiceProblem: running.voiceProblem,
    );
  }

  /// Takes the session off the screens at once and returns its result; null
  /// when it had not got as far as an engine.
  SessionEnded? _end() {
    _generation++;
    final running = _status.value;
    final engine = _engine;
    _engine = null;
    unawaited(_states?.cancel());
    _states = null;
    _playing.stop();
    if (running is! SessionRunning) return null;
    if (engine == null) {
      _status.value = const NoSession();
      return null;
    }
    final ended = SessionEnded(running.pack, engine.summary, _playing.elapsed);
    _status.value = ended;
    return ended;
  }

  @override
  Future<void> stop() async {
    final ended = _end();
    final generation = _generation;
    await _handler?.stop();
    if (ended != null && generation == _generation) {
      await speaker.speak(spokenResult(ended.summary, ended.practised));
    }
  }

  /// The farewell of a spoken stop, said before the app closes.
  Future<bool> _spokenStop() async {
    final ended = _end();
    final generation = _generation;
    await _handler?.detach();
    if (ended != null && generation == _generation) {
      await speaker.speak(spokenResult(ended.summary, ended.practised));
    }
    return generation == _generation;
  }

  @override
  Future<void> resume() async => _engine?.resume();

  @override
  Future<void> pause() async => _engine?.pause();

  @override
  Future<void> repeat() async => _engine?.repeat();

  @override
  Future<void> next() async => _engine?.next();

  @override
  Future<void> back() async => _engine?.back();

  @override
  void dismiss() {
    if (_status.value is! SessionEnded) return;
    // Whatever is next, a spoken stop's farewell must not close the app now.
    _generation++;
    _status.value = const NoSession();
    final handler = _handler;
    if (handler != null && !handler.hasSession) unawaited(handler.stop());
  }
}
