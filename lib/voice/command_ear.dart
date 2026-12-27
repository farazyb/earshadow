import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import '../audio/utterance_gate.dart';
import '../engine/ports.dart';
import 'sound_match.dart';
import 'voice_command.dart';

/// Finds the wake word and a command, said as one phrase, while it is spoken.
abstract class PhraseSpotter {
  /// The name of the phrase heard in the audio so far, if any.
  String? accept(Float32List samples);

  /// Forgets what was heard. Only safe in a pause, or a phrase is cut in half.
  void restart();
  void close();
}

/// Writes down a short stretch of speech.
abstract class SpeechReader {
  Future<String> read(Float32List samples);
  void close();
}

/// A stretch of speech, from its first loud window to its last.
class _Stretch {
  _Stretch(this.start);

  final int start;
  int end = 0;
  double peak = 0;

  /// A sample this large is speech.
  double level = 0;

  /// The session's count of commands when the speech was last heard.
  int actions = 0;

  String? spotted;

  /// Set once it has given a command or a miss: it gives no other.
  bool answered = false;
}

/// The time just after a miss in which a command counts without the wake word.
class _Window {
  _Window(this.after, this.until);

  /// Only speech that began after the missed speech ended.
  final int after;
  int until;
}

/// Decides what the learner said to the app, from microphone samples.
///
/// The keyword spotter hears a command as it is spoken. A short stretch of
/// speech it did not act on goes to a second, slower recogniser, which copes
/// with more accents; its text is matched by sound. Whatever is noticed and
/// not acted on is reported as a miss, so the learner can tell.
///
/// Time is counted in samples: the microphone runs for the whole session.
class CommandEar {
  CommandEar({
    required this.spotter,
    required this.session,
    required this.onCommand,
    required this.onMiss,
    this.reader,
    this.sampleRate = 16000,
    this.log,
    this.trace,
  }) {
    _gate = UtteranceGate(sampleRate: sampleRate, onWindow: _onWindow);
  }

  final PhraseSpotter spotter;

  /// Null until the second recogniser is loaded, and for good when its model
  /// is not on the phone.
  SpeechReader? reader;
  final SessionView session;
  final void Function(VoiceCommand) onCommand;

  /// Something for the app was noticed and not acted on; [hint] is true when
  /// it was the second in a row.
  final void Function(bool hint) onMiss;
  final void Function(String)? log;

  /// One line per stretch for debug and trial builds: what was measured, heard
  /// and decided. Never the sound.
  final void Function(String)? trace;
  final int sampleRate;

  /// True while the phone plays through its own speaker, where the microphone
  /// hears the app.
  bool loudspeaker = false;

  /// While true nothing heard becomes a command, then or later: the learner's
  /// own try is playing where the microphone hears it.
  set deaf(bool value) {
    if (value == _deaf) return;
    _deaf = value;
    if (value) {
      _stretch = null;
      _closedStretch = null;
      _window = null;
    } else {
      // So that no phrase begun before is finished now.
      spotter.restart();
    }
  }

  static const _longestStretch = 4.0;
  static const _closingQuiet = 0.5;
  static const _lead = 0.3;
  static const _tail = 0.4;
  static const _stale = 2.5;
  static const _bareWindow = 4.0;

  /// A window is part of a stretch when it is over twice the room's level and
  /// never under this, about twice the hiss of the phone's microphone in a
  /// quiet room; before the room is known, over the second value. Lower than
  /// the gate's quiet: there, a soft "skip" after "Coach" read as silence.
  static const _speechFloor = 0.005;
  static const _speechBeforeRoom = 0.03;

  late final UtteranceGate _gate;
  final _audio = Queue<(int, Float32List)>();
  var _total = 0;
  var _deaf = false;
  _Stretch? _stretch;
  _Stretch? _closedStretch;
  Future<void> _reading = Future.value();
  var _closed = false;

  VoiceCommand? _lastCommand;

  /// When the app began to answer the last command; speech begun before that
  /// and saying the same is the learner saying it twice.
  int _answeredAt = 0;
  var _misses = 0;
  _Window? _window;

  /// Stretches of the app's own voice; the end is null while it speaks.
  final _appVoice = <(int, int?)>[];

  /// The end of the speech being answered, until the answer is heard to begin.
  int? _unanswered;

  int _samples(double seconds) => (seconds * sampleRate).round();
  int _ms(int samples) => samples * 1000 ~/ sampleRate;

  /// Completes when every stretch so far has been read and decided.
  Future<void> get idle => _reading;

  /// Feeds microphone samples in order.
  void add(Float32List samples) {
    // The gate times a match from the samples it has seen, so it is fed no
    // further ahead of the spotter than one of its own windows.
    final slice = sampleRate ~/ 10;
    for (var at = 0; at < samples.length; at += slice) {
      final end = math.min(at + slice, samples.length);
      _addSlice(Float32List.sublistView(samples, at, end));
    }
  }

  void _addSlice(Float32List samples) {
    _audio.addLast((_total, Float32List.fromList(samples)));
    _total += samples.length;
    // Enough to cut the longest stretch with its lead and closing quiet.
    final oldest = _total - _samples(_longestStretch + _lead + 2);
    while (_audio.first.$1 + _audio.first.$2.length < oldest) {
      _audio.removeFirst();
    }
    _gate.add(samples);
    // One long-running keyword stream stops matching; a long pause is a safe
    // place to start a fresh one.
    if (_gate.takeLongPause()) spotter.restart();
    // The gate goes on hearing, so that its pauses match the room's.
    if (_deaf) return;
    final keyword = spotter.accept(samples);
    if (keyword != null) _onSpotted(keyword);
  }

  void _onWindow(int end, double peak, double? room) {
    if (_deaf) return;
    final level = room == null
        ? _speechBeforeRoom
        : math.max(_speechFloor, 2 * room);
    final loud = peak >= level;
    var stretch = _stretch;
    if (loud) {
      stretch ??= _stretch = _Stretch(end - sampleRate ~/ 10);
      stretch
        ..end = end
        ..peak = math.max(stretch.peak, peak)
        ..level = level
        ..actions = session.actions;
    } else if (stretch != null &&
        end - stretch.end >= _samples(_closingQuiet)) {
      _stretch = null;
      _closedStretch = stretch;
      _close(stretch);
    }
  }

  void _onSpotted(String keyword) {
    final command = VoiceCommand.fromKeywordName(keyword);
    if (command == null) return;
    final closed = _closedStretch;
    final stretch =
        _stretch ??
        (closed != null && _total - closed.end <= _samples(1.5)
            ? closed
            : null);
    if (!_gate.allows(keyword)) {
      // Left unanswered, so the second recogniser gets the stretch.
      log?.call('voice ignored $keyword inside a sentence');
      stretch?.spotted = '$keyword (turned away)';
      return;
    }
    stretch?.spotted = keyword;
    // Talk that never pauses is one endless stretch, so only a stretch short
    // enough to be one command holds back a second match.
    final short =
        stretch != null && _total - stretch.start <= _samples(_longestStretch);
    if (stretch != null && short && stretch.answered) return;
    if (loudspeaker && _overlapsAppVoice(_gate.utteranceStart, _total)) {
      _trace(stretch, 'ignored, the app was speaking');
      return;
    }
    stretch?.answered = true;
    final decision = _act(
      command,
      stretch?.start ?? _total,
      _total,
      session.actions,
    );
    _trace(stretch, decision);
  }

  void _close(_Stretch stretch) {
    final reader = this.reader;
    if (stretch.answered || reader == null) return;
    if (stretch.end - stretch.start > _samples(_longestStretch)) {
      _trace(stretch, 'too long for a command');
      return;
    }
    if (loudspeaker && _overlapsAppVoice(stretch.start, stretch.end)) {
      _trace(stretch, 'ignored, the app was speaking');
      return;
    }
    final audio = _cut(stretch);
    final sentence = session.sentence;
    final paused = session.paused;
    _reading = _reading.then((_) async {
      if (_closed) return;
      final String text;
      try {
        text = await reader.read(audio);
      } on Object catch (e) {
        log?.call('voice recogniser failed: ${e.runtimeType}');
        return;
      }
      if (_closed) return;
      // The spotter may have matched while the recogniser was at work.
      if (stretch.answered) return;
      _trace(stretch, _judge(stretch, text, sentence, paused), text);
    });
  }

  /// Acts on what the recogniser wrote and says what was decided.
  String _judge(_Stretch stretch, String text, String sentence, bool paused) {
    final window = _window;
    final asked =
        window != null &&
        stretch.start >= window.after &&
        stretch.start < window.until;
    final match = matchWithWakeWord(text);
    final command =
        match?.command ?? (asked ? matchBareCommand(text) : null);
    // Paused or just asked to repeat, any short speech was meant for the app.
    final meant =
        match != null ||
        command != null ||
        ((paused || asked) && text.contains(RegExp('[a-zA-Z]')));
    if (!meant) return 'not for the app';
    if (soundsLikeSentence(text, sentence, bare: asked)) {
      return "the learner's try";
    }
    stretch.answered = true;
    if (command == null) {
      _miss(stretch.end);
      return 'not understood';
    }
    return _act(command, stretch.start, stretch.end, stretch.actions);
  }

  String _act(VoiceCommand command, int start, int end, int actions) {
    if (command == _lastCommand && start < _answeredAt) {
      return 'said twice, ${command.name} acts once';
    }
    // Acting late would surprise the learner, who has moved on.
    if (_total - end > _samples(_stale) || session.actions != actions) {
      _miss(end);
      return '${command.name} came too late';
    }
    _lastCommand = command;
    _answeredAt = _total + _samples(_stale);
    _misses = 0;
    _window = null;
    _unanswered = end;
    log?.call('voice heard ${command.keywordName}');
    onCommand(command);
    return 'command ${command.name}';
  }

  void _miss(int speechEnd) {
    final hint = ++_misses >= 2;
    if (hint) _misses = 0;
    _window = hint
        ? null
        : _Window(speechEnd, _total + _samples(_bareWindow));
    _lastCommand = null;
    _unanswered = speechEnd;
    log?.call(hint ? 'voice asks again with the hint' : 'voice asks again');
    onMiss(hint);
  }

  /// Told when the app's own voice or tones start and stop.
  void appSpeaking(bool speaking) {
    final window = _window;
    if (speaking) {
      _appVoice.add((_total, null));
      if (_total < _answeredAt) _answeredAt = _total;
      final since = _unanswered;
      if (since != null) {
        trace?.call('answer began ${_ms(_total - since)} ms after speech ended');
        _unanswered = null;
      }
    } else if (_appVoice.isNotEmpty && _appVoice.last.$2 == null) {
      final began = _appVoice.last.$1;
      _appVoice.last = (began, _total);
      // The learner's time to answer starts when the app has finished asking.
      if (window != null && began <= window.until) {
        window.until = _total + _samples(_bareWindow);
      }
      _appVoice.removeWhere(
        (v) => v.$2 != null && v.$2! < _total - _samples(10),
      );
    }
  }

  bool _overlapsAppVoice(int start, int end) =>
      _appVoice.any((v) => start < (v.$2 ?? end) && end > v.$1);

  /// The stretch's speech with a little before and after, at a standard
  /// loudness. Cut at the first and last loud sample, not at the windows that
  /// hold them: the recogniser heard 4 of 216 quiet commands fewer with up to
  /// 100 ms more silence on each side.
  Float32List _cut(_Stretch stretch) {
    final first = _audio.first.$1;
    final from = math.max(stretch.start - _samples(_lead), first);
    final to = math.min(stretch.end + _samples(_tail), _total);
    final held = Float32List(to - from);
    for (final (at, samples) in _audio) {
      final a = math.max(at, from);
      final b = math.min(at + samples.length, to);
      if (a < b) held.setRange(a - from, b - from, samples, a - at);
    }
    var began = math.max(stretch.start - from, 0);
    var ended = stretch.end - from;
    while (began < ended && held[began].abs() < stretch.level) {
      began++;
    }
    while (ended > began && held[ended - 1].abs() < stretch.level) {
      ended--;
    }
    return _toStandardPeak(
      Float32List.sublistView(
        held,
        math.max(began - _samples(_lead), 0),
        math.min(ended + _samples(_tail), held.length),
      ),
    );
  }

  static Float32List _toStandardPeak(Float32List samples) {
    var peak = 0.0;
    for (final v in samples) {
      peak = math.max(peak, v.abs());
    }
    if (peak > 0) {
      for (var i = 0; i < samples.length; i++) {
        samples[i] *= 0.5 / peak;
      }
    }
    return samples;
  }

  /// Whether a recorded try is in fact something said to the app, so it is not
  /// sent to be scored. A take whose speech runs over 4 s never is.
  Future<bool> holdsCommand(Float32List take, String sentence) async {
    final reader = this.reader;
    if (reader == null) return false;
    final window = sampleRate ~/ 10;
    final peaks = [
      for (var at = 0; at + window <= take.length; at += window)
        Float32List.sublistView(
          take,
          at,
          at + window,
        ).fold(0.0, (p, v) => math.max(p, v.abs())),
    ];
    if (peaks.isEmpty) return false;
    final quiet = math.max(0.01, 2 * peaks.reduce(math.min));
    final first = peaks.indexWhere((p) => p >= quiet);
    if (first < 0) return false;
    final last = peaks.lastIndexWhere((p) => p >= quiet);
    if ((last + 1 - first) * window > _samples(_longestStretch)) return false;
    final from = math.max(first * window - _samples(_lead), 0);
    final to = math.min((last + 1) * window + _samples(_tail), take.length);
    final text = await reader.read(
      _toStandardPeak(Float32List.fromList(take.sublist(from, to))),
    );
    return matchWithWakeWord(text) != null &&
        !soundsLikeSentence(text, sentence);
  }

  void _trace(_Stretch? stretch, String decision, [String? text]) {
    if (trace == null || stretch == null) return;
    final end = stretch.end > stretch.start ? stretch.end : _total;
    trace!(
      'stretch ms=${_ms(end - stretch.start)} '
      'peak=${stretch.peak.toStringAsFixed(3)} '
      'spotter=${stretch.spotted ?? 'none'} '
      '${text == null ? '' : 'text="$text" '}'
      'decision=$decision',
    );
  }

  /// Nothing is decided after this; [idle] then completes once any reading in
  /// hand is done.
  void close() => _closed = true;
}
