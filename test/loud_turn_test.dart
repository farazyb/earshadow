// Intent (the task "Bring the tried Earshadow draft into the main version"):
// "end the turn on time in loud surroundings". In the phone trial, noise around
// the learner stayed above the fixed speech level, so turns ran to their 10 s
// limit. A quiet room's turn must still wait through a pause in the middle of a
// sentence.
//
// The levels are the trial's own readings, one for each tenth of a second.
import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';
import 'package:screenless_shadowing/audio/adapters.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';

import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

/// A loud room; the learner stops speaking 3.8 s in.
const _loudRoom = <double>[
  -39, -28, -40, -29, -26, -25, -21, -27, -30, -27, -26, -23, -28, -30, -26,
  -2, -2, -8, -18, -11, -18, -18, -7, -10, -26, -31, -16, -25, -8, -7, -9,
  -23, -27, -10, -3, -30, -20, -23, -39, -29, -35, -34, -31, -37, -39, -33,
  -36, -24, -32, -38, -27, -27, -25, -25, -31, -24, -24, -23, -26, -35, -23,
  -22, -22, -29, -27, -28, -29, -23, -25, -29, -26, -27, -26, -21, -30, -28,
  -29, -30, -25, -30, -26, -27, -24, -22, -33, -33, -33, -33, -23, -31, -30,
  -28, -28, -23, -32, -31, -24, -30, -22, -32, -37, -29, -28,
];

/// The same loud room; the learner stops speaking 2.5 s in.
const _shortAnswerInLoudRoom = <double>[
  -32, -27, -37, -37, -28, -35, -23, -33, -36, -28, -33, -23, -26, -19, -9,
  -6, -17, -12, -10, -23, -26, -13, -18, -20, -21, -24, -25, -23, -40, -28,
  -36, -36, -24, -35, -28, -29, -22, -23, -33, -37, -25, -23, -23, -37, -25,
  -26, -26, -23, -27, -28, -25, -28, -27, -27, -32, -28, -26, -23, -27, -30,
  -25, -23, -22, -24, -39, -25, -24, -24, -30, -40, -26, -27, -24, -28, -37,
  -34, -32, -29, -23, -31, -22, -22, -21, -21, -26, -26, -26, -30, -25, -32,
  -36, -25, -29, -24, -28, -28, -29, -27, -22, -23, -29, -22, -23, -22, -22,
];

/// A quiet room; the learner pauses for over a second, then speaks until 4.7 s.
const _pauseInQuietRoom = <double>[
  -54, -50, -33, -44, -6, -9, -17, -5, -15, -21, -8, -14, -17, -15, -23,
  -44, -55, -56, -51, -52, -62, -56, -62, -59, -60, -44, -51, -29, -50, -56,
  -56, -15, -3, -5, -8, -14, -21, -22, -14, -15, -21, -18, -11, -19, -20,
  -27, -46, -59, -57, -60, -58, -60, -59, -59, -58, -59, -59, -59, -59, -57,
];

/// A microphone that reports [levels] and keeps nothing.
class _Replay extends Fake implements AudioRecorder {
  _Replay(this.levels, this.now);

  final List<double> levels;
  final Duration Function() now;
  Duration? _began;
  Duration? lasted;

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    _began ??= now();
  }

  @override
  Stream<Amplitude> onAmplitudeChanged(Duration interval) {
    // Not Stream.periodic: the future its cancel returns never completes under
    // fakeAsync.
    Timer? tick;
    late final StreamController<Amplitude> readings;
    var i = 0;
    readings = StreamController(
      onListen: () => tick = Timer.periodic(interval, (_) {
        final level = i < levels.length ? levels[i++] : levels.last;
        readings.add(Amplitude(current: level, max: 0));
      }),
      onCancel: () async => tick?.cancel(),
    );
    return readings.stream;
  }

  @override
  Future<String?> stop() async {
    lasted ??= now() - _began!;
    return null;
  }

  @override
  Future<void> cancel() async {}
}

/// How long the first turn of a session records when the microphone reads
/// [levels].
Duration _turn(List<double> levels) {
  late Duration lasted;
  fakeAsync((async) {
    final microphone = _Replay(levels, () => async.elapsed);
    final engine = SessionEngine(
      pack: threeSentencePack(),
      player: FakePlayer(),
      speaker: FakeSpeaker(),
      store: MemoryStore(),
      scoring: Scoring(
        recorder: MicAttemptRecorder(
          recorder: microphone,
          tempDir: Directory.systemTemp,
        ),
        scorer: ScriptedScorer([goodAttempt]),
        mastery: MemoryMastery(),
      ),
    );
    engine.start();
    async.elapse(const Duration(seconds: 30));
    lasted = microphone.lasted!;
    engine.stop();
    async.flushMicrotasks();
  });
  return lasted;
}

Duration _seconds(double seconds) =>
    Duration(milliseconds: (seconds * 1000).round());

void main() {
  for (final (room, levels, spokeUntil) in [
    ('a loud room', _loudRoom, 3.8),
    ('a loud room after a short answer', _shortAnswerInLoudRoom, 2.5),
    ('a quiet room with a pause in the sentence', _pauseInQuietRoom, 4.7),
  ]) {
    test('in $room the turn ends soon after the learner stops', () {
      final lasted = _turn(levels);

      expect(lasted, greaterThan(_seconds(spokeUntil)));
      expect(lasted, lessThan(_seconds(spokeUntil + 2)));
    });
  }
}
