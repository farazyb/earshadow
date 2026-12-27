// Intent (the task "Bring the tried Earshadow draft into the main version"):
// the played-back try sounded "Dull, like a phone call" in the phone trial;
// make it clearer. The take was recorded at 16 kHz. It is now recorded at
// 48 kHz and played back as recorded, while what is checked on the phone and
// scored stays 16 kHz.
//
// The 48 kHz take is 1.5 s of a person reading (the bundled Gettysburg pack);
// the 16 kHz file is ffmpeg's copy of it.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/scoring/wav.dart';

import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

final _take = File('test/fixtures/take_48k.wav').readAsBytesSync();
final _reference = File('test/fixtures/take_16k.wav').readAsBytesSync();

int _rate(List<int> wav) => ByteData.sublistView(
  Uint8List.fromList(wav),
).getUint32(24, Endian.little);

/// The samples of a file whose data chunk is the last one.
List<int> _samples(List<int> wav) {
  final bytes = Uint8List.fromList(wav);
  final data = String.fromCharCodes(bytes).indexOf('data') + 8;
  final view = ByteData.sublistView(bytes);
  return [
    for (var at = data; at + 1 < bytes.length; at += 2)
      view.getInt16(at, Endian.little),
  ];
}

void main() {
  test('the copy for scoring is the take at 16 kHz', () {
    final copy = speechCopy(_take);

    expect(_rate(copy), 16000);
    final got = _samples(copy);
    final want = _samples(_reference);
    expect(got, hasLength(want.length));
    var error = 0.0;
    var signal = 0.0;
    for (var i = 0; i < got.length; i++) {
      error += math.pow(got[i] - want[i], 2);
      signal += math.pow(want[i], 2);
    }
    // Dropping two samples in three without filtering scores 0.13 here.
    expect(math.sqrt(error / signal), lessThan(0.07));
  });

  test('the try is played as recorded, and its 16 kHz copy is checked and '
      'scored', () {
    fakeAsync((async) {
      final player = FakePlayer();
      final scorer = ScriptedScorer([weakAttempt]);
      final checked = <List<int>>[];
      final engine = SessionEngine(
        pack: threeSentencePack(),
        player: player,
        speaker: FakeSpeaker(),
        store: MemoryStore(),
        scoring: Scoring(
          recorder: FakeRecorder(take: _take),
          scorer: scorer,
          mastery: MemoryMastery(),
          holdsCommand: (wav, sentence) async {
            checked.add(wav);
            return false;
          },
        ),
      );
      engine.start();
      async.elapse(const Duration(seconds: 12));

      expect(player.recordings.first, _take);
      expect(_rate(checked.first), 16000);
      expect(_rate(scorer.heard.first), 16000);
      engine.stop();
      async.flushMicrotasks();
    });
  });
}
