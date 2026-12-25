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

/// Spoken after the first stop. The wake word and "stop" are kept apart: the
/// microphone can hear the phone's own speaker, and "Coach stop" said by the
/// app would count as the second stop.
const stopPrompt = 'Paused. To end, say stop again after Coach.';

const _pressSkipPrompt = 'Not mastered yet. Press next again to skip.';

/// Spoken when a said "next" is held back by the gate; the wake word is kept
/// away from "next" for the same reason as in [stopPrompt].
const spokenSkipPrompt = 'Not mastered yet. To skip, say next again after Coach.';

/// Plays one sentence on a loop until a command moves on or, with scoring, an
/// attempt passes it. Repeat restarts the sentence, next and back move one
/// sentence, each announced by a spoken cue.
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
  int _totalLoops = 0;
  final _practised = <int>{};

  /// The latest overall score of each sentence scored in this session.
  final _scores = <String, int>{};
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

  /// A stopped engine never plays again, even for a command that arrives while
  /// it is still stopping.
  bool _stopped = false;

  int get index => _index;
  bool get playing => _playing;
  bool _stopAsked = false;
  Sentence get current => pack.sentences[_index];
  SessionState get state =>
      SessionState(index: _index, playing: _playing, loops: _loops);

  /// Resumes at the saved sentence and starts looping it.
  Future<void> start() async {
    final command = _generation;
    final saved = await store.loadIndex(pack.id);
    _index = (saved ?? 0).clamp(0, pack.sentences.length - 1);
    await store.saveLastPackId(pack.id);
    final resumed = saved != null && saved > 0;
    _scoringOn = scoring != null;
    if (scoring != null) _mastery = await scoring!.mastery.load(pack.id);
    _log('start pack=${pack.id} index=$_index resumed=$resumed '
        'scoring=$_scoringOn');
    _begin(
      command,
      '${resumed ? 'Resuming' : 'Starting'}. '
      'Sentence ${_index + 1} of ${pack.sentences.length}.'
      '${_scoringOn ? ' Scoring is on.' : ''}',
    );
  }

  Future<void> repeat() async {
    _log('repeat index=$_index');
    final command = await _halt();
    _loops = 0;
    _begin(command, null);
  }

  /// [spoken] words the refusal for a learner who is using their voice.
  Future<void> next({bool spoken = false}) async {
    final confirmed = _skipPending;
    final command = await _halt();
    if (_locked) {
      if (!confirmed) {
        _log('next refused index=$_index not mastered');
        // Armed after _begin, which clears the flag for every other way of
        // starting.
        if (_begin(command, spoken ? spokenSkipPrompt : _pressSkipPrompt)) {
          _skipPending = true;
        }
        return;
      }
      await _remember(current, Mastery.skipped);
      _log('skip index=$_index');
    }
    if (_index < pack.sentences.length - 1) {
      _practised.add(_index);
      await _move(command, _index + 1, 'next');
    } else if (!_scoringOn || !await _revisit(command)) {
      _log('next blocked at last index=$_index');
      _begin(command, 'Last sentence.');
    }
  }

  /// Gives up on the current sentence and moves on, without counting it as
  /// practised. Saying "skip" is deliberate, so unlike [next] on an unpassed
  /// sentence it needs no second time; with scoring the sentence is recorded as
  /// skipped and comes back at the end of the pack.
  Future<void> skip() async {
    final command = await _halt();
    final last = _index == pack.sentences.length - 1;
    if (last && !_scoringOn) {
      _log('skip blocked at last index=$_index');
      _begin(command, 'Last sentence.');
      return;
    }
    if (_locked) await _remember(current, Mastery.skipped);
    _log('skip index=$_index');
    const lead = 'Skipped. ';
    if (!last) {
      await _move(command, _index + 1, 'next', lead: lead);
    } else if (!await _revisit(command, lead)) {
      _begin(command, 'Last sentence.');
    }
  }

  /// Says where the learner is, then carries on with the same sentence.
  Future<void> whereAmI() async {
    _log('where index=$_index');
    final command = await _halt();
    _begin(
      command,
      'Sentence ${_index + 1} of ${pack.sentences.length}, '
      '${pack.title}.',
    );
  }

  /// Says how far the learner is, then carries on with the same sentence. With
  /// scoring that is the sentences passed and skipped; without, what was
  /// practised.
  Future<void> howAmIDoing() async {
    _log('progress index=$_index');
    final command = await _halt();
    _begin(command, _scoringOn ? _scoreReport() : _practiceReport());
  }

  String _scoreReport() {
    int count(Mastery m) =>
        pack.sentences.where((s) => _mastery[s.id] == m).length;
    final score = _scores[current.id];
    final here = score != null
        ? 'Your last score on this sentence was $score.'
        : _mastery[current.id] == Mastery.mastered
            ? 'You have passed this sentence.'
            : 'No score yet for this sentence.';
    return '${count(Mastery.mastered)} of ${pack.sentences.length} sentences '
        'passed, ${count(Mastery.skipped)} skipped. $here';
  }

  String _practiceReport() =>
      '${_practised.length} of ${pack.sentences.length} sentences practised. '
      '$_loops ${_loops == 1 ? 'play' : 'plays'} of this sentence, '
      '$_totalLoops in this session.';

  Future<void> back() async {
    final command = await _halt();
    if (_index == 0) {
      _log('back blocked at first index=$_index');
      _begin(command, 'First sentence.');
      return;
    }
    await _move(command, _index - 1, 'back');
  }

  Future<void> pause() async {
    _stopAsked = false;
    _log('pause index=$_index');
    await _halt();
    _emit();
  }

  /// Pauses and says so, for a spoken command: without a cue the learner
  /// cannot tell that the pause was heard.
  Future<void> pauseWithCue() async {
    await pause();
    await speaker.speak('Paused.');
  }

  /// First "stop" pauses and says how to end; the second, while still paused
  /// by that first one, returns true and the caller ends the session. Playing
  /// again, however it starts, or another pause, cancels the pending stop: a
  /// clip interrupted later halts playback without a pause. A
  /// misheard "stop" then costs a pause, not the whole screen-off session.
  Future<bool> stopOrAsk() async {
    if (_stopAsked && !_playing) return true;
    await pause();
    _stopAsked = true;
    await speaker.speak(stopPrompt);
    return false;
  }

  Future<void> resume() async {
    if (_playing) return;
    _log('resume index=$_index');
    final command = _generation;
    await speaker.stop();
    _begin(command, null);
  }

  Future<void> stop() async {
    _log('stop index=$_index');
    _stopped = true;
    await _halt();
    await _states.close();
  }

  /// A move takes effect even when a later command has arrived, so every press
  /// of next counts; only the playing is left to the later command.
  Future<void> _move(int command, int to, String why, {
    String lead = '',
    String? cue,
  }) async {
    _index = to;
    _loops = 0;
    await store.saveIndex(pack.id, _index);
    _log('$why index=$_index');
    _begin(command, cue ?? '${lead}Sentence ${_index + 1}.');
  }

  /// Goes back to the first skipped sentence; false when none is left.
  Future<bool> _revisit(int command, [String lead = '']) async {
    final skipped = [
      for (var i = 0; i < pack.sentences.length; i++)
        if (_mastery[pack.sentences[i].id] == Mastery.skipped) i,
    ];
    if (skipped.isEmpty) return false;
    final n = skipped.length;
    await _move(
      command,
      skipped.first,
      'revisit',
      lead: '${lead}You skipped $n ${n == 1 ? 'sentence' : 'sentences'}. ',
    );
    return true;
  }

  /// Whether next is held back: scoring is on and the sentence is not passed.
  bool get _locked => _scoringOn && _mastery[current.id] != Mastery.mastered;

  Future<void> _remember(Sentence sentence, Mastery mastery) async {
    if (_mastery[sentence.id] != Mastery.mastered) {
      _mastery[sentence.id] = mastery;
    }
    await scoring!.mastery.save(pack.id, sentence.id, mastery);
  }

  /// Silences everything and returns this command's number, for [_begin] to
  /// check after the waits.
  Future<int> _halt() async {
    final command = ++_generation;
    _playing = false;
    _skipPending = false;
    await player.stop();
    await _releaseMic();
    await speaker.stop();
    return command;
  }

  /// Discards any take and lets go of the earbuds' call link, which outlasts a
  /// finished take. Due whenever the session stops playing.
  Future<void> _releaseMic() async {
    try {
      await scoring?.recorder.cancel();
    } on Object catch (e) {
      _log('microphone release failed: ${e.runtimeType}');
    }
  }

  /// Starts looping, unless another command has arrived since [command]: a
  /// pause that came during a wait must stay in force.
  bool _begin(int command, String? cue) {
    if (_stopped || command != _generation) {
      _emit();
      return false;
    }
    final generation = ++_generation;
    _skipPending = false;
    _stopAsked = false;
    _playing = true;
    _emit();
    unawaited(_run(generation, cue));
    return true;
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
        await _releaseMic();
        return;
      }
      _loops++;
      _totalLoops++;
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
  /// speaking, when [window] passes with no speech, or at [cap]. The result
  /// says whether there was any speech.
  Future<bool> _listen(Stream<bool> voice, Duration window, Duration cap) {
    final done = Completer<bool>();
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
      done.complete(spoke);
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
  /// it there, and that recording is not scored. Returns true when this loop is
  /// over: the sentence was passed and the session moved on, or the loop was
  /// superseded.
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
      await _releaseMic();
      if (!live()) return true;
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
    _log('attempt recording index=$_index');
    final spoke = await _listen(s.recorder.voice, window, cap);
    if (!live()) return true;
    AttemptScore score;
    try {
      final wav = await s.recorder.stop();
      if (!live()) return true;
      _log('attempt recorded index=$_index bytes=${wav?.length ?? 0}');
      if (!spoke || wav == null) throw const AttemptNotHeard();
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
    _scores[sentence.id] = overall;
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
      await _move(generation, ahead, 'passed', lead: lead);
      return true;
    }
    // The end of the pack: go back for the sentences that were skipped.
    if (await _revisit(generation, lead)) return true;
    _log('pack finished index=$_index');
    final finished = ++_generation;
    _playing = false;
    _emit();
    await _releaseMic();
    if (finished == _generation) {
      await speaker.speak('${lead}That was the last sentence.');
    }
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
