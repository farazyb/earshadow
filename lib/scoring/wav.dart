import 'dart:math' as math;
import 'dart:typed_data';

/// The loudest sample in a 16-bit PCM WAV file, 0 to 32768, or 0 when the
/// bytes are not a WAV this reader understands.
int wavPeak(List<int> wav) {
  final data = _chunk(wav, 'data');
  if (data == null) return 0;
  var peak = 0;
  for (var i = data.$1; i + 1 < data.$2; i += 2) {
    final v = _s16(wav, i);
    if (v.abs() > peak) peak = v.abs();
  }
  return peak;
}

/// The rate the on-phone recognisers take, and enough for scoring.
const speechRate = 16000;

/// A mono 16-bit take at a whole multiple of [speechRate], brought down to it.
/// Anything else is returned as it is.
List<int> speechCopy(List<int> wav) {
  final format = _chunk(wav, 'fmt ');
  final data = _chunk(wav, 'data');
  if (format == null || data == null) return wav;
  final step = _u32(wav, format.$1 + 4) ~/ speechRate;
  if (step < 2 || _u32(wav, format.$1 + 4) % speechRate != 0) return wav;

  // What lies above half the new rate would fold down into the speech, so it
  // is filtered out first: a windowed sinc cut off just under that half.
  final half = 16 * step;
  final cutoff = 0.45 / step;
  final taps = [
    for (var k = -half; k <= half; k++)
      (k == 0
              ? 2 * cutoff
              : math.sin(2 * math.pi * cutoff * k) / (math.pi * k)) *
          (0.54 + 0.46 * math.cos(math.pi * k / half)),
  ];
  final gain = taps.fold(0.0, (sum, t) => sum + t);

  final samples = Int16List((data.$2 - data.$1) ~/ 2);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = _s16(wav, data.$1 + 2 * i);
  }
  final count = samples.length ~/ step;
  final out = ByteData(44 + 2 * count);
  void tag(int at, String name) {
    for (var i = 0; i < 4; i++) {
      out.setUint8(at + i, name.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  out.setUint32(4, 36 + 2 * count, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  out
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, speechRate, Endian.little)
    ..setUint32(28, speechRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  out.setUint32(40, 2 * count, Endian.little);
  for (var i = 0; i < count; i++) {
    final from = i * step - half;
    var sum = 0.0;
    for (var k = 0; k < taps.length; k++) {
      final at = from + k;
      if (at >= 0 && at < samples.length) sum += taps[k] * samples[at];
    }
    out.setInt16(
      44 + 2 * i,
      (sum / gain).round().clamp(-32768, 32767),
      Endian.little,
    );
  }
  return out.buffer.asUint8List();
}

/// Where the chunk named [name] starts and ends. Chunks are walked by name
/// because recorders put extra chunks before the data one, so its offset is not
/// fixed.
(int, int)? _chunk(List<int> wav, String name) {
  var at = 12;
  while (at + 8 <= wav.length) {
    final size = _u32(wav, at + 4);
    if (_tag(wav, at) == name) {
      return (at + 8, (at + 8 + size).clamp(0, wav.length));
    }
    at += 8 + size + (size.isOdd ? 1 : 0);
  }
  return null;
}

int _s16(List<int> b, int at) {
  final v = b[at] | (b[at + 1] << 8);
  return v >= 0x8000 ? v - 0x10000 : v;
}

String _tag(List<int> b, int at) => String.fromCharCodes(b.sublist(at, at + 4));

int _u32(List<int> b, int at) =>
    b[at] | (b[at + 1] << 8) | (b[at + 2] << 16) | (b[at + 3] << 24);
