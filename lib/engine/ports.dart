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

/// How well one spoken attempt matched the sentence, each part 0 to 100.
class AttemptScore {
  const AttemptScore({
    required this.vocabulary,
    required this.pronunciation,
    required this.fluency,
    this.weakestWord,
  });

  /// Accuracy of the words the learner said.
  final int vocabulary;

  /// Sounds, stress and intonation.
  final int pronunciation;

  /// Pace, pauses and smoothness.
  final int fluency;

  /// The word the model found least clear, when it named one.
  final String? weakestWord;

  int get overall => ((vocabulary + pronunciation + fluency) / 3).round();

  /// The weakest part, named for the spoken hint after a failed attempt.
  String get weakest {
    final parts = {
      'vocabulary': vocabulary,
      'pronunciation': pronunciation,
      'fluency': fluency,
    };
    return parts.entries.reduce((a, b) => b.value < a.value ? b : a).key;
  }
}

/// The attempt had no speech in it, so there was nothing to score.
class AttemptNotHeard implements Exception {
  const AttemptNotHeard();
}

/// Records the learner's microphone. [stop] returns the recording as WAV
/// bytes, or null when nothing was captured; [cancel] throws it away.
abstract class AttemptRecorder {
  /// While recording, true for each short moment the learner's voice is
  /// loud enough to be speech and false for each quiet one.
  Stream<bool> get voice;

  Future<void> start();
  Future<List<int>?> stop();
  Future<void> cancel();
}

/// Scores a WAV recording of the learner against the sentence they shadowed.
/// Throws [AttemptNotHeard] for a silent recording and any other error when
/// the score could not be had.
abstract class AttemptScorer {
  Future<AttemptScore> score(Sentence sentence, List<int> wav);
}

enum Mastery { skipped, mastered }

/// Which sentences of a pack the learner passed or skipped.
abstract class MasteryStore {
  Future<Map<String, Mastery>> load(String packId);

  /// A sentence that is already mastered stays mastered.
  Future<void> save(String packId, String sentenceId, Mastery mastery);
}

/// Everything the engine needs to score attempts and gate progress.
class Scoring {
  const Scoring({
    required this.recorder,
    required this.scorer,
    required this.mastery,
    this.passScore = 70,
    this.holdsCommand,
  });

  final AttemptRecorder recorder;
  final AttemptScorer scorer;
  final MasteryStore mastery;

  /// Lowest overall score that passes a sentence.
  final int passScore;

  /// Whether a recorded take is in fact something said to the app, checked on
  /// the phone so that a command is never sent or scored.
  final Future<bool> Function(List<int> wav, Sentence sentence)? holdsCommand;
}

/// Listens to the microphone for the wake word followed by a command.
/// [commands] emits once per spoken command to act on. [misses] emits when
/// something said to the app was not acted on, true when it was the second in
/// a row. [start] throws when the microphone cannot be used.
abstract class CommandListener {
  Stream<VoiceCommand> get commands;
  Stream<bool> get misses;

  /// Why the started listener hears less than it can, if it does.
  String? get notice;
  Future<void> start();
  Future<void> stop();
}

/// What the listener needs to know about the session it listens for.
abstract class SessionView {
  /// The text of the sentence being practised.
  String get sentence;
  bool get paused;

  /// Goes up with every command, press and pause.
  int get actions;
}

/// The short sounds of the app.
enum CueTone {
  /// The learner is now recorded.
  yourTurn,

  /// A spoken command was heard.
  heard,

  /// Something said to the app was not understood or came too late.
  notHeard,
}

abstract class CueTones {
  /// Completes when the tone has played.
  Future<void> play(CueTone tone);
}
