import 'dart:async';

import 'package:audio_service/audio_service.dart';

import '../engine/multi_press.dart';
import '../engine/session_engine.dart';

const repeatAction = 'repeat';

/// Exposes a [SessionEngine] to Android as a media session: lock-screen
/// controls, earbud buttons and the foreground playback service.
class SessionHandler extends BaseAudioHandler {
  SessionHandler() {
    _presses = MultiPressDetector(onCommand: _onPress);
  }

  // AudioService.init may run once per process, so the handler outlives
  // sessions and takes each new engine through [attach].
  SessionEngine? _engine;
  late final MultiPressDetector _presses;
  StreamSubscription<SessionState>? _subscription;

  SessionEngine get engine => _engine!;

  Future<void> attach(SessionEngine next) async {
    await _detach();
    _engine = next;
    _subscription = next.states.listen(_publish);
    _publish(next.state);
  }

  Future<void> _detach() async {
    await _subscription?.cancel();
    _subscription = null;
    await _engine?.stop();
    _engine = null;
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
        systemActions: const {MediaAction.skipToPrevious, MediaAction.skipToNext},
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
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name == repeatAction) await _engine?.repeat();
  }

  @override
  Future<void> stop() async {
    await _detach();
    await super.stop();
  }
}
