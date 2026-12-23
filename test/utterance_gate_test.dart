// Intent (the captain's words, "false triggers stay rare while shadowing"; and
// the bug it guards): "The coach told me to go back and repeat it next time",
// said as one sentence, was heard as the command "coach back" on the emulator.
// A command stands alone after a pause, so a match deep into continuous speech
// is a sentence, not a command. Each fixture is real recorded speech
// (Windows voices) and the match sample is where sherpa-onnx's keyword spotter
// reported it when the recording was replayed after one second of silence.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/audio/utterance_gate.dart';

UtteranceGate gateAt(String file, double gain, int matchSample) {
  final bytes = File('test/fixtures/voice/$file').readAsBytesSync();
  final pcm = ByteData.sublistView(bytes, 44);
  final speech = Float32List(pcm.lengthInBytes ~/ 2);
  for (var i = 0; i < speech.length; i++) {
    speech[i] = pcm.getInt16(i * 2, Endian.little) / 32768.0 * gain;
  }
  final heard = Float32List(matchSample)
    ..setRange(16000, matchSample, speech);
  final gate = UtteranceGate();
  for (var i = 0; i < heard.length; i += 1600) {
    gate.add(Float32List.sublistView(heard, i, i + 1600));
  }
  return gate;
}

void main() {
  test('"the coach told me to go back" matched 2.0 s into a sentence is ignored',
      () {
    final gate = gateAt('decoy1__david_r-1.wav', 0.4, 49600);
    expect(gate.allows('coach_back'), isFalse);
  });

  test('"Coach, back" matched 0.5 s after the first sound is allowed', () {
    final gate = gateAt('coach_back__david_r0.wav', 0.4, 38400);
    expect(gate.allows('coach_back'), isTrue);
  });

  test('the slowest "how am I doing" at 1.8 s is allowed, but a short command'
      ' that late would not be', () {
    final gate = gateAt('coach_how_am_i_doing__zira_r2.wav', 1.0, 44800);
    expect(gate.allows('coach_how_am_i_doing'), isTrue);
    expect(gate.allows('coach_back'), isFalse);
  });
}
