import 'dart:async';
import 'dart:io';

import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/pack/pack.dart';

/// Hands out a short recording per attempt, or throws when told the
/// microphone is unusable. As with the record package, a finished take leaves
/// the earbuds' call link up and only [cancel] drops it.
class FakeRecorder implements AttemptRecorder {
  FakeRecorder({
    this.broken = false,
    this.unreadable = false,
    this.openDelay = Duration.zero,
    this.cancelDelay = Duration.zero,
    this.silent = false,
    this.take = const [1, 2, 3, 4],
  });

  /// What a finished recording holds.
  final List<int> take;

  final bool broken;

  /// The recording cannot be read back when the attempt ends.
  final bool unreadable;

  /// How long the microphone takes to open. A [cancel] that lands meanwhile
  /// finds nothing to stop, and the recording still begins.
  final Duration openDelay;

  /// How long [cancel] takes, as when it waits behind an opening call link.
  final Duration cancelDelay;

  /// The learner says nothing. Otherwise they speak once, 2.3 s in, so the
  /// take ends 3.8 s after it began.
  final bool silent;
  var recording = false;
  var linkUp = false;
  Timer? _speech;
  var started = 0;

  /// Tests push the learner's voice here, as the microphone adapter would.
  final voiceLevels = StreamController<bool>.broadcast();

  @override
  Stream<bool> get voice => voiceLevels.stream;
  var cancelled = 0;

  @override
  Future<void> start() async {
    if (openDelay > Duration.zero) await Future<void>.delayed(openDelay);
    linkUp = true;
    if (broken) throw StateError('no microphone');
    recording = true;
    started++;
    if (!silent) {
      _speech = Timer(
        const Duration(milliseconds: 2300),
        () => voiceLevels.add(true),
      );
    }
  }

  @override
  Future<List<int>?> stop() async {
    _speech?.cancel();
    recording = false;
    if (unreadable) throw const FileSystemException('cannot read attempt.wav');
    return take;
  }

  @override
  Future<void> cancel() async {
    if (cancelDelay > Duration.zero) await Future<void>.delayed(cancelDelay);
    _speech?.cancel();
    if (recording) cancelled++;
    recording = false;
    linkUp = false;
  }
}

/// Answers each attempt from a script of outcomes: an [AttemptScore], or an
/// exception to throw. Repeats the last outcome when the script runs out.
class ScriptedScorer implements AttemptScorer {
  ScriptedScorer(this.outcomes, {this.delay = Duration.zero});

  final List<Object> outcomes;

  /// How long the answer takes, as over a slow link.
  final Duration delay;
  final scored = <String>[];

  /// The recordings sent, in order.
  final heard = <List<int>>[];

  @override
  Future<AttemptScore> score(Sentence sentence, List<int> wav) async {
    scored.add(sentence.id);
    heard.add(wav);
    final next = outcomes.length > 1 ? outcomes.removeAt(0) : outcomes.first;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (next is AttemptScore) return next;
    throw next;
  }
}

class MemoryMastery implements MasteryStore {
  final saved = <String, Map<String, Mastery>>{};

  @override
  Future<Map<String, Mastery>> load(String packId) async =>
      Map.of(saved[packId] ?? {});

  @override
  Future<void> save(String packId, String sentenceId, Mastery mastery) async {
    final pack = saved.putIfAbsent(packId, () => {});
    if (pack[sentenceId] != Mastery.mastered) pack[sentenceId] = mastery;
  }
}

/// A pass: marks averaging 85.
const goodAttempt =
    AttemptScore(vocabulary: 92, pronunciation: 80, fluency: 83);

/// A miss: marks averaging 62, pronunciation weakest.
const weakAttempt =
    AttemptScore(vocabulary: 70, pronunciation: 48, fluency: 68);

/// Each tone takes [length] to play, 0.16 s for the turn tone's own.
class FakeTones implements CueTones {
  FakeTones([this.length = const Duration(milliseconds: 160)]);

  final Duration length;
  final played = <CueTone>[];

  @override
  Future<void> play(CueTone tone) {
    played.add(tone);
    return Future<void>.delayed(length);
  }
}
