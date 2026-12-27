import 'dart:collection';
import 'dart:typed_data';

/// Tells a command said on its own from the same words inside a sentence, and
/// finds the pauses in the talk.
///
/// A spoken command starts after a pause and ends soon after, while a wake word
/// inside a sentence ("the coach told me to go back") sits in speech that has
/// already run for seconds. Recorded Windows voices had every command matched
/// within 1.2 s of the first sound (1.8 s for the slowest on the long
/// phrases); voices that pause after "Coach" reach 1.9 s on the others.
/// Sentences that fooled the spotter mostly did so as "coach back", from 1.5 s
/// in (the one heard on the emulator 2.0 s in), so "back" alone keeps the
/// tighter limit.
///
/// Quiet is judged against the room, not a fixed level: a bus keeps every
/// 100 ms window above any level that suits a silent room, and speech from a
/// phone in a pocket stays under one that suits a bus.
class UtteranceGate {
  UtteranceGate({this.sampleRate = 16000, this.onWindow});

  final int sampleRate;

  /// Told of each 100 ms window as it closes: the sample it ends before, its
  /// loudest sample and the room's level, null until that is known.
  final void Function(int end, double peak, double? room)? onWindow;

  /// A pause this long starts a new utterance. 300 ms is shorter than the
  /// pause a person leaves after "Coach" and longer than a gap between words.
  static const _pauseWindows = 3;

  /// A pause this long ends a stretch of talk; see [takeLongPause].
  static const _longPauseWindows = 10;

  /// The room's level is the quietest window of the last five seconds. A
  /// window counts as quiet below this many times that level.
  static const _levelWindows = 50;
  static const _quietFactor = 2.0;

  /// Quiet never means louder than this before the room's level is known (the
  /// first two seconds), and never means quieter than [_quietFloor], which sits
  /// above a microphone's own hiss.
  static const _startupQuietPeak = 0.03;
  static const _startupWindows = 20;
  static const _quietFloor = 0.01;

  static const backCommandLimit = Duration(milliseconds: 1500);
  static const shortCommandLimit = Duration(milliseconds: 2000);
  static const longCommandLimit = Duration(milliseconds: 2500);
  static const _longCommands = {'coach_where_am_i', 'coach_how_am_i_doing'};

  late final int _windowSamples = sampleRate ~/ 10;
  final _recentPeaks = Queue<double>();
  var _total = 0;
  var _windowPeak = 0.0;
  var _windowFill = 0;
  var _quiet = _pauseWindows;
  var _start = 0;
  var _spokeSincePause = false;

  /// Feeds microphone samples in order.
  void add(Float32List samples) {
    for (final v in samples) {
      final a = v.abs();
      if (a > _windowPeak) _windowPeak = a;
      _total++;
      _windowFill++;
      if (_windowFill < _windowSamples) continue;
      _closeWindow();
    }
  }

  void _closeWindow() {
    final peak = _windowPeak;
    _windowPeak = 0;
    final windowStart = _total - _windowFill;
    _windowFill = 0;
    _recentPeaks.addLast(peak);
    if (_recentPeaks.length > _levelWindows) _recentPeaks.removeFirst();
    if (peak < _quietBelow) {
      _quiet++;
    } else {
      if (_quiet >= _pauseWindows) _start = windowStart;
      _quiet = 0;
      _spokeSincePause = true;
    }
    onWindow?.call(_total, peak, _room);
  }

  /// The sample at which the latest stretch of talk after a pause began.
  int get utteranceStart => _start;

  double? get _room => _recentPeaks.length < _startupWindows
      ? null
      : _recentPeaks.reduce((a, b) => a < b ? a : b);

  double get _quietBelow {
    final room = _room;
    if (room == null) return _startupQuietPeak;
    final limit = room * _quietFactor;
    return limit < _quietFloor ? _quietFloor : limit;
  }

  /// True once after a long pause that follows talk: the moment to start a
  /// fresh keyword stream, because no phrase is cut in half there.
  bool takeLongPause() {
    if (!_spokeSincePause || _quiet < _longPauseWindows) return false;
    _spokeSincePause = false;
    return true;
  }

  /// Whether a match of [keyword] happening now sits close enough to the start
  /// of its speech to be a command rather than part of a sentence.
  bool allows(String keyword) {
    final spoken = Duration(
      microseconds: (_total - _start) * 1000000 ~/ sampleRate,
    );
    final limit = _longCommands.contains(keyword)
        ? longCommandLimit
        : keyword == 'coach_back'
        ? backCommandLimit
        : shortCommandLimit;
    return spoken <= limit;
  }
}
