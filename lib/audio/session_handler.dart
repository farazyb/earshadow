import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart' show SystemNavigator;

import '../engine/multi_press.dart';
import '../engine/ports.dart';
import '../engine/session_engine.dart';
import '../voice/voice_command.dart';

const repeatAction = 'repeat';

/// Exposes a [SessionEngine] to Android as a media session: lock-screen
/// controls, earbud buttons and the foreground playback service.
class SessionHandler extends BaseAudioHandler {
  SessionHandler({Future<void> Function()? closeApp})
    : _closeApp = closeApp ?? SystemNavigator.pop {
    _presses = MultiPressDetector(onCommand: _onPress);
  }

  // AudioService.init may run once per process, so the handler outlives
  // sessions and takes each new engine through [attach].
  SessionEngine? _engine;
  late final MultiPressDetector _presses;
  StreamSubscription<SessionState>? _subscription;
  final Future<void> Function() _closeApp;
  CommandListener? _listener;
  StreamSubscription<VoiceCommand>? _voice;

  SessionEngine get engine => _engine!;
  bool get hasSession => _engine != null;

  Future<void> attach(SessionEngine next) async {
    await _detach();
    _engine = next;
    _subscription = next.states.listen(_publish);
    _publish(next.state);
  }

  /// Starts voice control for the attached session. Call it after the engine
  /// has started: the microphone must open once the foreground service is up,
  /// or Android silences it as soon as the screen turns off. A listener that
  /// cannot start leaves the session running without voice control and the
  /// reason is returned, so the setup screen can show it.
  Future<String?> listenTo(CommandListener listener) async {
    unawaited(_voice?.cancel());
    await _listener?.stop();
    _listener = null;
    try {
      await listener.start();
    } on Object catch (e) {
      // A start that failed after the model loaded still holds the spotter.
      await listener.stop();
      return 'Voice commands are off: ${e is StateError ? e.message : e}. The earbud button still works.';
    }
    _listener = listener;
    _voice = listener.commands.listen(_onVoice);
    return null;
  }

  Future<void> _detach() async {
    // Not awaited: a spoken stop arrives here from inside this very
    // subscription's event, and a cancel made from within the event completes
    // only after the event handler returns, which would wait on itself.
    unawaited(_voice?.cancel());
    _voice = null;
    await _listener?.stop();
    _listener = null;
    await _subscription?.cancel();
    _subscription = null;
    await _engine?.stop();
    _engine = null;
  }

  void _onVoice(VoiceCommand command) {
    final e = _engine;
    if (e == null) return;
    unawaited(applyVoiceCommand(e, command, stop: _stopAndClose));
  }

  // audio_service keeps its foreground service, with the microphone type and
  // a notification, for as long as the activity is alive, because the activity
  // holds the service bound. Closing the app is what ends the service after
  // a spoken stop, when nobody is looking at the screen to tap Stop.
  Future<void> _stopAndClose() async {
    await stop();
    await _closeApp();
  }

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

  void _publish(SessionState s) {
    final sentence = engine.pack.sentences[s.index];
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
        playing: s.playing,
      ),
    );
  }

  /// Earbud buttons arrive here; a headset button is one press, whatever
  /// the number of clicks, so the burst is counted by [MultiPressDetector].
  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    if (_engine == null) return;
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
    await _detach();
    await super.stop();
  }
}
