// Intent (the captain's words, "false triggers stay rare while shadowing"; and
// the bug it guards): "The coach told me to go back and repeat it next time",
// said as one sentence, was heard as the command "coach back" on the emulator.
// A command stands alone after a pause, so a match deep into continuous speech
// is a sentence, not a command. Each fixture is real recorded speech
// (Windows voices) and the match sample is where sherpa-onnx's keyword spotter
// reported it when the recording was replayed after one second of silence.
// The second bug guarded: a 1.5 s limit for every command turned away "stop",
// "pause", "skip" and the like from voices that pause after "Coach".
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/audio/utterance_gate.dart';

/// Background hiss with a fixed seed: uniform noise of at most [peak].
Float32List noise(int length, double peak) {
  var seed = 12345;
  return Float32List.fromList([
    for (var i = 0; i < length; i++)
      () {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        return (seed / 0x7fffffff * 2 - 1) * peak;
      }(),
  ]);
}

UtteranceGate gateAt(
  String file,
  double gain,
  int matchSample, {
  double noisePeak = 0.0,
  int leadSamples = 16000,
}) {
  final bytes = File('test/fixtures/voice/$file').readAsBytesSync();
  final pcm = ByteData.sublistView(bytes, 44);
  final speech = Float32List(pcm.lengthInBytes ~/ 2);
  for (var i = 0; i < speech.length; i++) {
    speech[i] = pcm.getInt16(i * 2, Endian.little) / 32768.0 * gain;
  }
  final end = matchSample - 16000 + leadSamples;
  final heard = Float32List(end)..setRange(leadSamples, end, speech);
  if (noisePeak > 0) {
    final hiss = noise(end, noisePeak);
    for (var i = 0; i < heard.length; i++) {
      heard[i] += hiss[i];
    }
  }
  final gate = UtteranceGate();
  for (var i = 0; i < heard.length; i += 1600) {
    gate.add(Float32List.sublistView(heard, i, i + 1600));
  }
  return gate;
}

void main() {
  test(
    '"the coach told me to go back" matched 2.0 s into a sentence is ignored',
    () {
      final gate = gateAt('decoy1__david_r-1.wav', 0.4, 49600);
      expect(gate.allows('coach_back'), isFalse);
    },
  );

  test('"Coach, back" matched 0.5 s after the first sound is allowed', () {
    final gate = gateAt('coach_back__david_r0.wav', 0.4, 38400);
    expect(gate.allows('coach_back'), isTrue);
  });

  test('1.8 s after the first sound "how am I doing" and "stop" are allowed, '
      'but "back" is not', () {
    final gate = gateAt('coach_how_am_i_doing__zira_r2.wav', 1.0, 44800);
    expect(gate.allows('coach_how_am_i_doing'), isTrue);
    expect(gate.allows('coach_stop'), isTrue);
    expect(gate.allows('coach_back'), isFalse);
  });

  // The phone's microphone is not the emulator's (speech starts after 3 s,
  // once the gate has judged the room's level): a street or a bus keeps the
  // level high between words, and a phone in a pocket hears speech faintly.
  test('a command in street noise (hiss up to 0.08 all along) is allowed, the '
      'decoy sentence is not', () {
    expect(
      gateAt(
        'coach_back__david_r0.wav',
        0.4,
        38400,
        noisePeak: 0.08,
        leadSamples: 48000,
      ).allows('coach_back'),
      isTrue,
    );
    expect(
      gateAt(
        'decoy1__david_r-1.wav',
        0.4,
        49600,
        noisePeak: 0.08,
        leadSamples: 48000,
      ).allows('coach_back'),
      isFalse,
    );
  });

  test('a command from a phone in a pocket (speech 20 dB down) is allowed, '
      'the decoy sentence is not', () {
    expect(
      gateAt(
        'coach_back__david_r0.wav',
        0.04,
        38400,
        noisePeak: 0.002,
        leadSamples: 48000,
      ).allows('coach_back'),
      isTrue,
    );
    expect(
      gateAt(
        'decoy1__david_r-1.wav',
        0.04,
        49600,
        noisePeak: 0.002,
        leadSamples: 48000,
      ).allows('coach_back'),
      isFalse,
    );
  });

  test('a long pause after talk asks for a fresh keyword stream once', () {
    final gate = UtteranceGate();
    final talk = Float32List(16000)..fillRange(0, 16000, 0.3);
    gate.add(talk);
    expect(gate.takeLongPause(), isFalse);
    // Two seconds of silence let the room level settle, then the pause counts.
    gate.add(Float32List(16000 * 2));
    expect(gate.takeLongPause(), isTrue);
    expect(gate.takeLongPause(), isFalse);
  });
}
