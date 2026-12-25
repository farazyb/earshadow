import 'dart:async';

import '../pack/pack.dart';
import 'ports.dart';

class SessionState {
  const SessionState({
    required this.index,
    required this.playing,
    required this.loops,
  });

  final int index;
  final bool playing;

  /// Completed plays of the current sentence since it was entered.
  final int loops;
}

/// Plays one sentence on a loop until told otherwise. Repeat restarts the
/// sentence, next and back move one sentence, each announced by a spoken cue.
class SessionEngine {
  SessionEngine({
    required this.pack,
    required this.player,
    required this.speaker,
    required this.store,
    this.scoring,
    this.log,
    this.shadowGap = const Duration(milliseconds: 800),
    this.trailingSilence = const Duration(seconds: 1),
  });

  final Pack pack;
  final ClipPlayer player;
  final CueSpeaker speaker;
  final ProgressStore store;

  /// Null for a plain looping session; otherwise each attempt is recorded and
  /// scored and a sentence must be passed, or skipped by a confirmed second
  /// press of next, before the session moves on.
  final Scoring? scoring;
  final void Function(String)? log;

  /// Silence after each play, added to the clip's own length, so the learner
  /// can shadow the sentence before it comes round again.
  final Duration shadowGap;

  /// With scoring on, an attempt ends this long after the learner's last
  /// sound, so a slow speaker is not cut off mid-sentence.
  final Duration trailingSilence;

  final _states = StreamController<SessionState>.broadcast();
  Stream<SessionState> get states => _states.stream;

  int _index = 0;
  int _loops = 0;
  bool _playing = false;
  Map<String, Mastery> _mastery = {};

  /// False once the microphone proved unusable, so the session carries on as
  /// a plain loop instead of gating on scores it can never get.
  bool _scoringOn = false;

  /// Set by a refused next; the following next, with nothing in between,
  /// skips the sentence.
  bool _skipPending = false;

  /// Bumped by every command; a loop that sees a newer value has been
  /// superseded and must not touch the player again.
  int _generation = 0;

  int get index => _index;
  bool get playing => _playing;
  Sentence get current => pack.sentences[_index];
  SessionState get state =>
      SessionState(index: _index, playing: _playing, loops: _loops);

  /// Resumes at the saved sentence and starts looping it.
  Future<void> start() async {
    final saved = await store.loadIndex(pack.id);
    _index = (saved ?? 0).clamp(0, pack.sentences.length - 1);
    await store.saveLastPackId(pack.id);
    final resumed = saved != null && saved > 0;
    _scoringOn = scoring != null;
    if (scoring != null) _mastery = await scoring!.mastery.load(pack.id);
    _log('start pack=${pack.id} index=$_index resumed=$resumed '
        'scoring=$_scoringOn');
    _begin(
      '${resumed ? 'Resuming' : 'Starting'}. '
      'Sentence ${_index + 1} of ${pack.sentences.length}.'
      '${_scoringOn ? ' Scoring is on.' : ''}',
    );
  }

  Future<void> repeat() async {
    _log('repeat index=$_index');
    await _halt();
    _loops = 0;
    _begin(null);
  }

  Future<void> next() async {
    final confirmed = _skipPending;
    await _halt();
    if (_index == pack.sentences.length - 1) {
      _log('next blocked at last index=$_index');
      _begin('Last sentence.');
      return;
    }
    if (_locked) {
      if (!confirmed) {
        _log('next refused index=$_index not mastered');
        _begin('Not mastered yet. Press next again to skip.');
        // After _begin, which clears the flag for every other way of starting.
        _skipPending = true;
        return;
      }
      await _remember(current, Mastery.skipped);
      _log('skip index=$_index');
    }
    await _move(_index + 1, 'next');
  }

  Future<void> back() async {
    await _halt();
    if (_index == 0) {
      _log('back blocked at first index=$_index');
      _begin('First sentence.');
      return;
    }
    await _move(_index - 1, 'back');
  }

  Future<void> pause() async {
    _log('pause index=$_index');
    await _halt();
    _emit();
  }

  Future<void> resume() async {
    if (_playing) return;
    _log('resume index=$_index');
    _begin(null);
  }

  Future<void> stop() async {
    _log('stop index=$_index');
    await _halt();
    await _states.close();
  }

  Future<void> _move(int to, String why, [String lead = '']) async {
    _index = to;
    _loops = 0;
    await store.saveIndex(pack.id, _index);
    _log('$why index=$_index');
    _begin('${lead}Sentence ${_index + 1}.');
  }

  /// Whether next is held back: scoring is on and the sentence is not passed.
  bool get _locked => _scoringOn && _mastery[current.id] != Mastery.mastered;

  Future<void> _remember(Sentence sentence, Mastery mastery) async {
    if (_mastery[sentence.id] != Mastery.mastered) {
      _mastery[sentence.id] = mastery;
    }
    await scoring!.mastery.save(pack.id, sentence.id, mastery);
  }

  Future<void> _halt() async {
    _generation++;
    _playing = false;
    _skipPending = false;
    await player.stop();
    if (_scoringOn) await scoring!.recorder.cancel();
    await speaker.stop();
  }

  void _begin(String? cue) {
    final generation = ++_generation;
    _skipPending = false;
    _playing = true;
    _emit();
    unawaited(_run(generation, cue));
  }

  Future<void> _run(int generation, String? cue) async {
    bool live() => generation == _generation;
    if (cue != null) {
      _log('cue "$cue"');
      await speaker.speak(cue);
      if (live()) _log('cue spoken "$cue"');
    }
    while (live()) {
      final sentence = current;
      final completed = await player.play(pack, sentence);
      if (!live()) return;
      if (!completed) {
        // Replaying after an interruption would sound out of the phone
        // speaker; wait for the learner to resume instead.
        _log('interrupted index=$_index');
        _generation++;
        _playing = false;
        _emit();
        return;
      }
      _loops++;
      _log('loop index=$_index loops=$_loops ms=${sentence.durationMs}');
      _emit();
      final window = Duration(milliseconds: sentence.durationMs) + shadowGap;
      if (_scoringOn) {
        final cap = Duration(milliseconds: sentence.durationMs * 2);
        if (await _attempt(generation, sentence, window,
            cap > window ? cap : window)) {
          return;
        }
      } else {
        await Future<void>.delayed(window);
      }
    }
  }

  /// Completes when the learner has been quiet for [trailingSilence] after
  /// speaking, when [window] passes with no speech, or at [cap].
  Future<void> _listen(Stream<bool> voice, Duration window, Duration cap) {
    final done = Completer<void>();
    var spoke = false;
    Timer? quiet;
    late final Timer noSpeech;
    late final Timer capTimer;
    late final StreamSubscription<bool> sub;
    void finish() {
      if (done.isCompleted) return;
      quiet?.cancel();
      noSpeech.cancel();
      capTimer.cancel();
      sub.cancel();
      done.complete();
    }

    sub = voice.listen((loud) {
      if (!loud) return;
      spoke = true;
      quiet?.cancel();
      quiet = Timer(trailingSilence, finish);
    });
    noSpeech = Timer(window, () {
      if (!spoke) finish();
    });
    capTimer = Timer(cap, finish);
    return done.future;
  }

  /// Records the learner, scores it and speaks the result. Recording ends
  /// [trailingSilence] after the last sound once the learner has spoken, and
  /// at [cap] at the latest; a learner who has said nothing by [window] ends
  /// it there. Returns true when this loop is over: the sentence was passed and the
  /// session moved on, or the loop was superseded.
  Future<bool> _attempt(
    int generation,
    Sentence sentence,
    Duration window,
    Duration cap,
  ) async {
    bool live() => generation == _generation;
    final s = scoring!;
    try {
      await s.recorder.start();
    } on Object catch (e) {
      _log('recorder unavailable: ${e.runtimeType}');
      if (!live()) return true;
      _scoringOn = false;
      await speaker.speak('The microphone is not available. Scoring is off.');
      await Future<void>.delayed(window);
      return !live();
    }
    // A command that arrived while the microphone was still opening found
    // nothing to cancel.
    if (!live()) {
      await s.recorder.cancel();
      return true;
    }
    await _listen(s.recorder.voice, window, cap);
    if (!live()) return true;
    AttemptScore score;
    try {
      final wav = await s.recorder.stop();
      if (!live()) return true;
      _log('attempt recorded index=$_index bytes=${wav?.length ?? 0}');
      if (wav == null) throw const AttemptNotHeard();
      score = await s.scorer.score(sentence, wav);
    } on AttemptNotHeard {
      _log('attempt not heard index=$_index');
      if (live()) await speaker.speak('I did not hear you. Try again.');
      return !live();
    } on Object catch (e) {
      _log('score failed: ${e.runtimeType}');
      if (live()) await speaker.speak('Could not score that attempt.');
      return !live();
    }
    if (!live()) return true;
    final overall = score.overall;
    _log('scored index=$_index overall=$overall v=${score.vocabulary} '
        'p=${score.pronunciation} f=${score.fluency}');
    if (overall < s.passScore) {
      final word = score.weakestWord;
      await speaker.speak(
        'Score $overall. '
        '${word != null ? 'The word $word was unclear.' : 'Work on ${score.weakest}.'}'
        ' Try again.',
      );
      return !live();
    }
    await _remember(sentence, Mastery.mastered);
    if (!live()) return true;
    final lead = 'Score $overall. Passed. ';
    final ahead = _firstUnmasteredAfter(_index);
    if (ahead != null) {
      await _move(ahead, 'passed', lead);
      return true;
    }
    // The end of the pack: go back for the sentences that were skipped.
    final skipped = [
      for (var i = 0; i < pack.sentences.length; i++)
        if (_mastery[pack.sentences[i].id] == Mastery.skipped) i,
    ];
    if (skipped.isNotEmpty) {
      final n = skipped.length;
      await _move(
        skipped.first,
        'revisit',
        '${lead}You skipped $n ${n == 1 ? 'sentence' : 'sentences'}. ',
      );
      return true;
    }
    _log('pack finished index=$_index');
    _generation++;
    _playing = false;
    _emit();
    await speaker.speak('${lead}That was the last sentence.');
    return true;
  }

  int? _firstUnmasteredAfter(int index) {
    for (var i = index + 1; i < pack.sentences.length; i++) {
      if (_mastery[pack.sentences[i].id] != Mastery.mastered) return i;
    }
    return null;
  }

  void _emit() {
    if (!_states.isClosed) _states.add(state);
  }

  void _log(String message) => log?.call(message);
}
