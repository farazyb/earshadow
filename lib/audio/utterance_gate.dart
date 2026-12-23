import 'dart:typed_data';

/// Tells a command said on its own from the same words inside a sentence.
///
/// A spoken command starts after a pause and ends soon after, while a wake word
/// inside a sentence ("the coach told me to go back") sits in speech that has
/// already run for seconds. In recorded speech every command was matched within
/// 1.2 s of the first sound (1.8 s for the slowest voice on the long phrases),
/// and the sentence decoy that fooled the spotter was matched 2.0 s in.
class UtteranceGate {
  UtteranceGate({this.sampleRate = 16000});

  final int sampleRate;

  /// A pause this long starts a new utterance. 300 ms is shorter than the
  /// pause a person leaves after "Coach" and longer than a gap between words.
  static const _pauseWindows = 3;
  static const _quietPeak = 0.03;
  static const shortCommandLimit = Duration(milliseconds: 1500);
  static const longCommandLimit = Duration(milliseconds: 2500);
  static const _longCommands = {'coach_where_am_i', 'coach_how_am_i_doing'};

  late final int _windowSamples = sampleRate ~/ 10;
  var _total = 0;
  var _windowPeak = 0.0;
  var _windowFill = 0;
  var _quiet = _pauseWindows;
  var _start = 0;

  /// Feeds microphone samples in order.
  void add(Float32List samples) {
    for (final v in samples) {
      final a = v.abs();
      if (a > _windowPeak) _windowPeak = a;
      _total++;
      _windowFill++;
      if (_windowFill < _windowSamples) continue;
      if (_windowPeak < _quietPeak) {
        _quiet++;
      } else {
        if (_quiet >= _pauseWindows) _start = _total - _windowFill;
        _quiet = 0;
      }
      _windowPeak = 0;
      _windowFill = 0;
    }
  }

  /// Whether a match of [keyword] happening now sits close enough to the start
  /// of its speech to be a command rather than part of a sentence.
  bool allows(String keyword) {
    final spoken = Duration(microseconds: (_total - _start) * 1000000 ~/ sampleRate);
    final limit =
        _longCommands.contains(keyword) ? longCommandLimit : shortCommandLimit;
    return spoken <= limit;
  }
}
