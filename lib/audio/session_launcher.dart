import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/ports.dart';
import '../engine/session_engine.dart';
import '../meaning/meaning_models.dart';
import '../meaning/meaning_settings.dart';
import '../meaning/mlkit_translator.dart';
import '../meaning/saved_meanings.dart';
import '../pack/my_sentences.dart';
import '../pack/pack.dart';
import '../scoring/openrouter_scorer.dart';
import '../review/history.dart';
import '../review/review_book.dart';
import '../scoring/scoring_settings.dart';
import 'adapters.dart';
import 'app_voice.dart';
import 'phone_voice.dart';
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
  final _voice = TtsCueSpeaker();
  late final speaker = QueuedCueSpeaker(
    AnnouncedSpeaker(_voice, _appVoice),
  );

  /// Shared with the screens, so that a download is asked for once.
  late final meaningModels = MeaningModels(
    translator: MlKitTranslator(),
    hasVoice: _voice.speaks,
    log: (m) => debugPrint('[meaning] $m'),
  );

  /// The same voice, writing the clips of the owner's own sentences.
  late final ClipVoice clipVoice = PhoneVoice(speaker, _voice);

  final _status = ValueNotifier<SessionStatus>(const NoSession());

  @override
  ValueListenable<SessionStatus> get status => _status;

  SessionEngine? _engine;
  StreamSubscription<SessionState>? _states;
  Future<void>? _holding;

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

  Future<SessionHandler> _service() => _initing ??= AudioService.init(
    builder: SessionHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId:
          'app.shadowing.screenless_shadowing.session',
      androidNotificationChannelName: 'Shadowing session',
      androidStopForegroundOnPause: false,
    ),
  );

  @override
  Future<void> holdService() => _holding = _hold();

  Future<void> _hold() async {
    try {
      // Without the permission Android refuses the service. The start asks for
      // it, so nothing is asked here.
      if (!await _microphone.hasPermission(request: false)) return;
      final handler = _handler = await _service();
      handler.hold();
    } on Object catch (e) {
      // The start that follows meets the same failure and reports it.
      debugPrint('[session] service not held: ${e.runtimeType}');
    }
  }

  @override
  Future<void> releaseService() async {
    await _holding;
    if (_status.value is! SessionRunning) await _handler?.close();
  }

  @override
  Future<void> start(Pack pack) => _start(pack);

  @override
  Future<void> startToday(List<Pack> packs, Duration length) =>
      _start(null, packs: packs, length: length);

  @override
  Future<void> startSentences(List<PracticeItem> items, Duration length) =>
      _start(
        null,
        packs: {for (final item in items) item.pack}.toList(),
        items: items,
        length: length,
      );

  /// Runs [pack] in order, or without one a timed session over [items], by
  /// default what is ready across [packs].
  Future<void> _start(
    Pack? pack, {
    List<Pack> packs = const [],
    List<PracticeItem>? items,
    Duration length = Duration.zero,
  }) async {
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
      final handler = _handler = await _service();
      if (stale()) return;
      await _player.stop();
      // Made once the engine is, which it listens for.
      late final SherpaCommandListener listener;
      final mastery = PrefsMasteryStore(prefs);
      final store = PrefsProgressStore(prefs);
      final scoring = settings.active
          ? Scoring(
              recorder: recorder,
              scorer: OpenRouterScorer(
                apiKey: settings.key,
                model: settings.model ?? OpenRouterScorer.defaultModel,
                baseUrl: settings.baseUrl ?? 'https://openrouter.ai/api/v1',
              ),
              mastery: mastery,
              passScore: settings.passScore,
              holdsCommand: (wav, sentence) =>
                  listener.holdsCommand(wav, sentence.text),
            )
          : null;
      final hearYourself =
          settings.mode == PracticeMode.hearYourself ? recorder : null;
      void log(String m) => debugPrint('[session] $m');
      final book = ReviewBook(
        prefs,
        mastery: mastery,
        history: await FileHistory.open(),
        log: log,
      );
      await book.load(pack == null ? packs : [pack]);
      if (stale()) return;
      final meaningSettings = MeaningSettings(prefs);
      final language = meaningSettings.language;
      final meanings = language == null
          ? null
          : SavedMeanings(prefs, language, meaningModels);
      final SessionEngine engine;
      if (pack != null) {
        engine = SessionEngine(
          pack: pack,
          player: _player,
          speaker: speaker,
          tones: _tones,
          store: store,
          scoring: scoring,
          hearYourself: hearYourself,
          ears: handler,
          practice: book,
          meanings: meanings,
          slowFirst: meaningSettings.slowFirst,
          log: log,
        );
      } else {
        final list = items ?? book.ready(packs).inOrder;
        if (list.isEmpty) {
          _status.value = const NoSession();
          await handler.close();
          await speaker.speak(nothingDue);
          return;
        }
        engine = SessionEngine.timed(
          items: list,
          length: length,
          player: _player,
          speaker: speaker,
          tones: _tones,
          store: store,
          scoring: scoring,
          hearYourself: hearYourself,
          ears: handler,
          practice: book,
          meanings: meanings,
          slowFirst: meaningSettings.slowFirst,
          log: log,
        );
      }
      listener = SherpaCommandListener(
        session: engine,
        appVoice: _appVoice,
        log: (m) => debugPrint('[voice] $m'),
      );
      handler.onSpokenStop = _finish;
      handler.onStopRequested = stop;
      await handler.attach(engine);
      if (stale()) {
        // With a newer session starting, only this engine must go.
        if (_status.value is SessionRunning) {
          await engine.stop();
        } else {
          await handler.close();
        }
        return;
      }
      _engine = engine;
      _states = engine.states.listen(
        (state) => _onState(pack, state),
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
        await _handler?.close();
      }
      rethrow;
    }
  }

  void _onState(Pack? pack, SessionState state) {
    final running = _status.value;
    if (running is! SessionRunning) return;
    _status.value = SessionRunning(
      pack,
      state: state,
      voiceProblem: running.voiceProblem,
    );
    // A timed session ran out; the app stays open to show the result.
    if (state.over) unawaited(_finish());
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
    if (running is! SessionRunning) return null;
    if (engine == null) {
      _status.value = const NoSession();
      return null;
    }
    final ended = SessionEnded(running.pack, engine.summary, engine.practised);
    _status.value = ended;
    return ended;
  }

  @override
  Future<void> stop() => _finish();

  /// The one way a session ends. The result is said while the service is
  /// still up, so that it is heard whole with the screen off. False when a
  /// new session or a dismissal took over meanwhile.
  Future<bool> _finish() async {
    final ended = _end();
    final generation = _generation;
    await _handler?.detach();
    if (ended != null && generation == _generation) {
      await speaker.speak(spokenResult(ended.summary, ended.practised));
    }
    if (generation != _generation) return false;
    await _handler?.close();
    return true;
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
    if (handler != null && !handler.hasSession) unawaited(handler.close());
  }
}
