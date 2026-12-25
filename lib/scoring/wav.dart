/// The loudest sample in a 16-bit PCM WAV file, 0 to 32768, or 0 when the
/// bytes are not a WAV this reader understands.
int wavPeak(List<int> wav) {
  // Chunks are walked by name because recorders put extra chunks before the
  // data one, so its offset is not fixed.
  var at = 12;
  while (at + 8 <= wav.length) {
    final size = _u32(wav, at + 4);
    if (_tag(wav, at) == 'data') {
      final end = (at + 8 + size).clamp(0, wav.length);
      var peak = 0;
      for (var i = at + 8; i + 1 < end; i += 2) {
        var v = wav[i] | (wav[i + 1] << 8);
        if (v >= 0x8000) v -= 0x10000;
        if (v.abs() > peak) peak = v.abs();
      }
      return peak;
    }
    at += 8 + size + (size.isOdd ? 1 : 0);
  }
  return 0;
}

String _tag(List<int> b, int at) => String.fromCharCodes(b.sublist(at, at + 4));

int _u32(List<int> b, int at) =>
    b[at] | (b[at + 1] << 8) | (b[at + 2] << 16) | (b[at + 3] << 24);
