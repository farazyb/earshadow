import 'dart:async';

import 'package:just_audio/just_audio.dart';

import '../engine/ports.dart';

/// Knows when the app itself is making a sound the learner is meant to hear
/// as the app: a cue, a tone, or their own try played back. The listener must
/// not take it for the learner.
class AppVoice {
  // Synchronous, so the listener marks the sample at which the sound began.
  final _speaking = StreamController<bool>.broadcast(sync: true);
  var _sounds = 0;

  /// True when the app starts making a sound, false when it has gone quiet.
  Stream<bool> get speaking => _speaking.stream;

  Future<T> during<T>(Future<T> Function() sound) async {
    if (_sounds++ == 0) _speaking.add(true);
    try {
      return await sound();
    } finally {
      if (--_sounds == 0) _speaking.add(false);
    }
  }
}

/// A speaker whose lines count as the app's voice.
class AnnouncedSpeaker implements CueSpeaker {
  AnnouncedSpeaker(this._inner, this._voice);

  final CueSpeaker _inner;
  final AppVoice _voice;

  @override
  Future<void> speak(String text, {String? language}) =>
      _voice.during(() => _inner.speak(text, language: language));

  @override
  Future<void> stop() => _inner.stop();
}

/// Plays the app's tones, made by tool/make_tones.py.
class AssetCueTones implements CueTones {
  AssetCueTones(this._voice, {this.log});

  final AppVoice _voice;
  final void Function(String)? log;
  final _player = AudioPlayer();

  @override
  Future<void> play(CueTone tone) => switch (tone) {
    // Not announced as the app's voice: the learner starts speaking right
    // after it, and on the loudspeaker their words would be ignored with it.
    CueTone.yourTurn => _play('your_turn'),
    CueTone.heard => _voice.during(() => _play('heard')),
    CueTone.notHeard => _voice.during(() => _play('not_heard')),
  };

  Future<void> _play(String file) async {
    try {
      await _player.setAudioSource(AudioSource.asset('assets/tones/$file.wav'));
      // play() never returns when audio focus is refused.
      await _player.play().timeout(const Duration(seconds: 1), onTimeout: () {});
      // just_audio leaves playing true after a clip ends, and would then start
      // the next one by itself.
      await _player.pause();
    } on Object catch (e) {
      // A tone that cannot play must not stop the session.
      log?.call('tone failed: ${e.runtimeType}');
    }
  }
}
