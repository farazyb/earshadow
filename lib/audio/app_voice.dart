import 'package:just_audio/just_audio.dart';

import '../engine/ports.dart';

/// Plays the app's tones, made by tool/make_tones.py.
class AssetCueTones implements CueTones {
  AssetCueTones({this.log});

  final void Function(String)? log;
  final _player = AudioPlayer();

  @override
  Future<void> play(CueTone tone) async {
    final file = switch (tone) {
      CueTone.yourTurn => 'your_turn',
    };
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
