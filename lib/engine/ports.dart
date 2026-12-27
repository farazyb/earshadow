import '../pack/pack.dart';
import '../voice/voice_command.dart';

/// Plays one clip, or the learner's try. [play] completes when playback ends
/// and says whether the clip played to its end; it is false when [stop] was
/// called or the system interrupted playback (earbuds unplugged, audio focus
/// lost or refused).
abstract class ClipPlayer {
  /// [speed] slows or hastens the voice and keeps its pitch.
  Future<bool> play(Pack pack, Sentence sentence, {double speed = 1});

  /// Plays a take of [AttemptRecorder] and completes as [play] does. No copy of
  /// it is left behind, however the playback ends.
  Future<bool> playRecording(List<int> wav);

  Future<void> stop();
}

/// Keeps the voice listener from taking the learner's played-back try for the
/// learner speaking now.
abstract class TryEars {
  /// Call, and wait for it, before the try plays.
  Future<void> cover();

  /// Call once the try has stopped sounding.
  void uncover();
}

/// Speaks short cues with the phone's own voice. [speak] completes when the
/// cue has been spoken, [stop] is called or speech fails.
abstract class CueSpeaker {
  /// [language] is the BCP 47 tag of [text]'s language; null is English.
  Future<void> speak(String text, {String? language});
  Future<void> stop();
}

/// What sentences mean in the learner's own language.
abstract class Meanings {
  /// The BCP 47 tag of that language.
  String get language;

  /// The meaning of [item]; null when it cannot be had now.
  Future<String?> of(PracticeItem item);

  /// Whether the phone has a voice for [language].
  Future<bool> hasVoice();

  /// Said when [of] gave nothing.
  String get missingNotice;

  /// Said when the phone has no voice for [language].
  String get silentNotice;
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

/// Why an attempt got no score.
enum ScoringProblem {
  keyRefused,
  noCredit,
  modelRefused,
  unreachable,
  busy,
  unusable;

  /// Whether every later attempt would fail the same way until the learner or
  /// the app changes something.
  bool get lasting =>
      this == keyRefused || this == noCredit || this == modelRefused;
}

/// The score could not be had.
class ScoringFailure implements Exception {
  const ScoringFailure(this.problem, this.detail);
  final ScoringProblem problem;

  /// For the log, so it never holds the key or anything of the request.
  final String detail;

  @override
  String toString() => 'ScoringFailure: ${problem.name}, $detail';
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
/// Throws [AttemptNotHeard] for a silent recording and [ScoringFailure] when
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

/// Hears what was practised, for the review schedule and the history. Every
/// change is visible to the next read at once; the future is the write to
/// disk and never fails a session.
abstract class PracticeLog {
  /// Whether the sentence was never practised.
  bool isNew(PracticeItem item);

  /// One play of the sentence with the learner's turn, however it ended.
  /// [marks] and [unclearWord] are null when the turn was not scored.
  Future<void> tried(
    PracticeItem item, {
    required Duration took,
    AttemptScore? marks,
    String? unclearWord,
  });

  Future<void> passed(PracticeItem item);
  Future<void> skipped(PracticeItem item);

  /// Whether the sentence now comes back tomorrow.
  bool backTomorrow(PracticeItem item);
}

/// Listens to the microphone for the wake word followed by a command.
/// [commands] emits once per spoken command to act on. [misses] emits when
/// something said to the app was not acted on, true when it was the second in
/// a row. [start] throws when the microphone cannot be used.
abstract class CommandListener {
  Stream<VoiceCommand> get commands;

  /// While true, nothing heard becomes a command, then or later.
  set deaf(bool value);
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
