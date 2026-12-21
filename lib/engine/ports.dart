import '../pack/pack.dart';

/// Plays one clip. [play] completes when the clip ends or [stop] is called.
abstract class ClipPlayer {
  Future<void> play(Pack pack, Sentence sentence);
  Future<void> stop();
}

/// Speaks short cues with the phone's own voice. [speak] completes when the
/// cue has been spoken or [stop] is called.
abstract class CueSpeaker {
  Future<void> speak(String text);
  Future<void> stop();
}

abstract class ProgressStore {
  Future<int?> loadIndex(String packId);
  Future<void> saveIndex(String packId, int index);
  Future<String?> loadLastPackId();
  Future<void> saveLastPackId(String packId);
}
