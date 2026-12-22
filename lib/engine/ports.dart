import '../pack/pack.dart';
import '../voice/voice_command.dart';

/// Plays one clip. [play] completes when playback ends and says whether the
/// clip played to its end; it is false when [stop] was called or the system
/// interrupted playback (earbuds unplugged, audio focus lost or refused).
abstract class ClipPlayer {
  Future<bool> play(Pack pack, Sentence sentence);
  Future<void> stop();
}

/// Speaks short cues with the phone's own voice. [speak] completes when the
/// cue has been spoken, [stop] is called or speech fails.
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

/// Listens to the microphone for the wake word followed by a command.
/// [commands] emits once per spoken command; [start] throws when the
/// microphone cannot be used.
abstract class CommandListener {
  Stream<VoiceCommand> get commands;
  Future<void> start();
  Future<void> stop();
}
