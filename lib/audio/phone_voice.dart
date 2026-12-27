import 'package:just_audio/just_audio.dart';

import '../pack/my_sentences.dart';
import 'adapters.dart';
import 'queued_speaker.dart';

/// Clips in the phone's own voice, with no server.
class PhoneVoice implements ClipVoice {
  PhoneVoice(this._queue, this._tts);

  /// Holds spoken lines back while a file is written by the same engine.
  final QueuedCueSpeaker _queue;
  final TtsCueSpeaker _tts;

  @override
  Future<Duration> make(String text, String path) async {
    await _queue.exclusive(() => _tts.writeToFile(text, path));
    // Read from the file itself: the engine chooses the sound format.
    final player = AudioPlayer();
    try {
      final length = await player.setFilePath(path);
      if (length == null || length == Duration.zero) {
        throw StateError('The voice wrote an empty file');
      }
      return length;
    } finally {
      await player.dispose();
    }
  }
}
