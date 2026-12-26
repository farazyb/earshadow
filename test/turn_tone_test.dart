// Intent (the approved plan for clearer practice): "Play a 0.16 s tone at 660
// Hz once recording has started".
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the turn tone is 0.16 s at 660 Hz', () {
    final bytes = File('assets/tones/your_turn.wav').readAsBytesSync();
    final header = ByteData.sublistView(bytes, 0, 44);
    final rate = header.getUint32(24, Endian.little);
    final data = ByteData.sublistView(bytes, 44);
    final samples = [
      for (var i = 0; i + 1 < data.lengthInBytes; i += 2)
        data.getInt16(i, Endian.little),
    ];
    var rises = 0;
    for (var i = 1; i < samples.length; i++) {
      if (samples[i - 1] < 0 && samples[i] >= 0) rises++;
    }
    final seconds = samples.length / rate;

    expect(seconds, closeTo(0.16, 0.001));
    expect(rises / seconds, closeTo(660, 10));
  });
}
