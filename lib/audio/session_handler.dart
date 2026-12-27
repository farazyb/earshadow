import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show SystemNavigator;

import '../engine/multi_press.dart';
import '../engine/ports.dart';
import '../engine/session_engine.dart';
import '../voice/voice_command.dart';
import 'device.dart';
import 'session_control.dart';

const repeatAction = 'repeat';

/// Exposes a [SessionEngine] to Android as a media session: lock-screen
/// controls, earbud buttons and the foreground playback service.
class SessionHandler extends BaseAudioHandler implements TryEars {
  SessionHandler({
    Future<void> Function()? closeApp,
    Future<bool?> Function()? earbudsConnected,
    Future<void> Function()? endService,
    Stream<void> Function()? outputChanges,
  }) : _endService = endService ?? Device().endService,
       _outputChanges = outputChanges ?? Device().outputChanges,
       _closeApp = closeApp ?? SystemNavigator.pop,
       _earbudsConnected = earbudsConnected ?? Device().earbudsConnected {
    _presses = MultiPressDetector(onCommand: _onPress);
  }

  // AudioService.init may run once per process, so the handler outlives
  // sessions and takes each new engine through [attach].
  SessionEngine? _engine;
  late final MultiPressDetector _presses;
  StreamSubscription<SessionState>? _subscription;
  final Future<void> Function() _closeApp;
  final Future<bool?> Function() _earbudsConnected;
  final Future<void> Function() _endService;
  final Stream<void> Function() _outputChanges;
  StreamSubscription<void>? _outputs;

  /// Whether earbuds were connected when last asked; null when not known.
  bool? _earbudsIn;

  /// Runs while earbuds that just connected are still being put in.
  Timer? _settling;

  /// Putting an earbud in touches it. In the phone trial that touch came 3 s
  /// after the earbuds reconnected and restarted the sentence.
  static const _puttingIn = Duration(seconds: 5);
  CommandListener? _listener;

  /// Whether the try now playing can reach the microphone.
  bool _covered = false;
  StreamSubscription<VoiceCommand>? _voice;
  StreamSubscription<bool>? _misses;

  SessionEngine get engine => _engine!;
  bool get hasSession => _engine != null;

  /// Whether the service is up ahead of an engine that has not played yet.
  bool _held = false;

  /// Puts the service in the foreground before there is a session; see
  /// [SessionControl.holdService]. Only a playing state does that, so it stays
  /// playing until the engine plays or [close].
  void hold() {
    if (_engine != null) return;
    _held = true;
    mediaItem.add(const MediaItem(id: 'ready', title: 'Get ready'));
    playbackState.add(
      PlaybackState(processingState: AudioProcessingState.ready, playing: true),
    );
  }

  Future<void> attach(SessionEngine next) async {
    await _detach();
    _engine = next;
    _published = null;
    _subscription = next.states.listen(_publish);
    _publish(next.state);
    // Not waited for: a phone slow to answer must not hold the session back.
    _outputs = _outputChanges().listen(
      (_) => unawaited(_lookForEarbuds()),
      // Without these events only the touch of putting earbuds in gets through.
      onError: (Object e) =>
          debugPrint('[session] outputs unknown: ${e.runtimeType}'),
    );
    unawaited(_lookForEarbuds());
  }

  Future<void> _lookForEarbuds() async {
    final now = await _earbudsConnected();
    if (now == true && _earbudsIn == false) {
      _settling?.cancel();
      _settling = Timer(_puttingIn, () {});
    }
    if (now != null) _earbudsIn = now;
  }

  /// Starts voice control for the attached session. Call it after the engine
  /// has started: the microphone must open once the foreground service is up,
  /// or Android silences it as soon as the screen turns off. A listener that
  /// cannot start leaves the session running without voice control and the
  /// reason is returned, so the session screen can show it. So is the notice of
  /// one that started but hears less than it can.
  Future<String?> listenTo(CommandListener listener) async {
    final engine = _engine;
    unawaited(_voice?.cancel());
    unawaited(_misses?.cancel());
    await _listener?.stop();
    _listener = null;
    try {
      await listener.start();
    } on Object catch (e) {
      // A start that failed after the model loaded still holds the spotter.
      await listener.stop();
      return 'Voice commands are off: ${e is StateError ? e.message : e}. The earbud button still works.';
    }
    // The session may have been stopped while the model was loading; the
    // microphone must not stay open for it.
    if (!identical(engine, _engine)) {
      await listener.stop();
      return null;
    }
    _listener = listener..deaf = _covered;
    _voice = listener.commands.listen(_onVoice);
    _misses = listener.misses.listen(
      (hint) => unawaited(_engine?.askAgain(hint: hint)),
    );
    return listener.notice;
  }

  /// With earbuds the try goes into the ear, out of the microphone's reach, and
  /// the learner can still speak a command over it. Out of a loudspeaker the
  /// microphone hears it, so nothing is taken for a command meanwhile.
  @override
  Future<void> cover() async {
    // A phone that does not answer is treated as playing out loud.
    final earbuds = await _earbudsConnected()
        .then((connected) => connected == true)
        .timeout(const Duration(seconds: 1), onTimeout: () => false);
    _covered = !earbuds;
    _listener?.deaf = _covered;
  }

  @override
  void uncover() {
    _covered = false;
    _listener?.deaf = false;
  }

  /// Ends the engine first, so sound stops at once, then the microphone.
  Future<void> _detach() async {
    // Not awaited: a spoken stop arrives here from inside this very
    // subscription's event, and a cancel made from within the event completes
    // only after the event handler returns, which would wait on itself.
    unawaited(_voice?.cancel());
    _voice = null;
    unawaited(_misses?.cancel());
    _misses = null;
    await _subscription?.cancel();
    _subscription = null;
    unawaited(_outputs?.cancel());
    _outputs = null;
    _settling?.cancel();
    _earbudsIn = null;
    final engine = _engine;
    _engine = null;
    await engine?.stop();
    final listener = _listener;
    _listener = null;
    await listener?.stop();
  }

  void _onVoice(VoiceCommand command) {
    final e = _engine;
    if (e == null) return;
    unawaited(applyVoiceCommand(e, command, stop: _stopAndClose));
  }

  /// Called when a spoken stop ends the session, in place of [stop] alone.
  /// Completes once the farewell has been said, with false when a new session
  /// started meanwhile and the app must stay.
  Future<bool> Function()? onSpokenStop;

  /// Ends the session as the app's own Stop does, for a stop the system asks
  /// for, as when the notification is swiped away.
  Future<void> Function()? onStopRequested;

  Future<void> _stopAndClose() async {
    final farewell = onSpokenStop;
    if (farewell != null && !await farewell()) return;
    await close();
    await _closeApp();
  }

  /// Ends the session and leaves the service up, so the farewell can be said.
  Future<void> detach() => _detach();

  void _onPress(PressCommand command) {
    if (_engine == null) return;
    switch (command) {
      case PressCommand.repeat:
        engine.repeat();
      case PressCommand.next:
        engine.next();
      case PressCommand.back:
        engine.back();
    }
  }

  /// The system is only told what it shows; a change of phase is not news to
  /// it.
  (int, bool)? _published;

  void _publish(SessionState s) {
    if (s.playing) _held = false;
    if (_published == (s.index, s.playing)) return;
    _published = (s.index, s.playing);
    final sentence = engine.current;
    mediaItem.add(
      MediaItem(
        id: '${engine.pack.id}/${sentence.id}',
        title: sentence.text,
        album: engine.pack.title,
        duration: Duration(milliseconds: sentence.durationMs),
      ),
    );
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          MediaControl.custom(
            androidIcon: 'drawable/ic_repeat',
            label: 'Repeat',
            name: repeatAction,
          ),
          if (s.playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.skipToPrevious,
          MediaAction.skipToNext,
        },
        androidCompactActionIndices: const [0, 1, 3],
        processingState: AudioProcessingState.ready,
        // A new engine is not playing yet, and a service that drops out of
        // playing cannot come back with the screen off.
        playing: s.playing || _held,
      ),
    );
  }

  /// Earbud buttons arrive here; a headset button is one press, whatever
  /// the number of clicks, so the burst is counted by [MultiPressDetector].
  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    if (_engine == null || (_settling?.isActive ?? false)) return;
    switch (button) {
      case MediaButton.media:
        _presses.press();
      case MediaButton.next:
        await engine.next();
      case MediaButton.previous:
        await engine.back();
    }
  }

  @override
  Future<void> play() async => _engine?.resume();

  @override
  Future<void> pause() async => _engine?.pause();

  @override
  Future<void> skipToNext() async => _engine?.next();

  @override
  Future<void> skipToPrevious() async => _engine?.back();

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    if (name == repeatAction) await _engine?.repeat();
  }

  @override
  Future<void> stop() async {
    final requested = onStopRequested;
    if (requested != null && hasSession) return requested();
    await close();
  }

  /// Ends the session and the foreground service with its notification.
  Future<void> close() async {
    await _detach();
    _published = null;
    _held = false;
    // `playing` must drop, or the next session's start is no change to
    // audio_service and it never returns to the foreground.
    playbackState.add(
      playbackState.value.copyWith(
        controls: [],
        playing: false,
        processingState: AudioProcessingState.idle,
      ),
    );
    // The activity holds the service bound, so audio_service's own stop
    // leaves it in the foreground.
    await _endService();
  }
}
