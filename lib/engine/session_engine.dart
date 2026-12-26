import 'dart:async';

import '../pack/pack.dart';
import 'ports.dart';

/// What the session is doing, for the screen. [meaning] and [youSaid] belong
/// to steps the engine does not run yet.
enum SessionPhase { meaning, listen, yourTurn, checking, score, youSaid, paused }

/// The marks of the attempt just scored.
class AttemptResult {
  const AttemptResult({
    required this.index,
    required this.score,
    required this.passed,
    this.unclearWord,
  });

  /// The sentence that was scored, which after a pass is no longer the current
  /// one.
  final int index;
  final int score;
  final bool passed;
  final String? unclearWord;
}

/// What a session added up to, for the result screen and its spoken summary.
class SessionSummary {
  const SessionSummary({
    required this.scored,
    required this.passed,
    required this.practised,
    required this.skipped,
    this.hardestWord,
  });

  /// Whether attempts were marked, which decides if [passed] means anything.
  final bool scored;

  /// Sentences passed in this session.
  final int passed;

  /// Sentences heard to the end at least once in this session.
  final int practised;

  /// Sentences skipped in this session and not passed since.
  final int skipped;

  /// The word most often named unclear, the latest of equals.
  final String? hardestWord;
}

class SessionState {
  const SessionState({
    required this.index,
    required this.playing,
    required this.loops,
    this.phase = SessionPhase.paused,
    this.result,
    this.finished = false,
  });

  final int index;
  final bool playing;

  /// Completed plays of the current sentence since it was entered.
  final int loops;

  final SessionPhase phase;

  /// Set while [phase] is [SessionPhase.score].
  final AttemptResult? result;

  /// The last sentence of the pack was passed, so nothing is left to play.
  final bool finished;
}

/// Spoken after the first stop. The wake word and "stop" are kept apart: the
/// microphone can hear the phone's own speaker, and "Coach stop" said by the
/// app would count as the second stop.
const stopPrompt = 'Paused. To end, say stop again after Coach.';

/// Said after the low tone, when something said to the app was not acted on.
const askAgainPrompt = 'Say that again.';

/// Said instead, the second time in a row.
const commandsHint = 'Say next, back, repeat, skip, pause, resume or stop '
    'after Coach. The earbud button works too.';

/// How long the loop waits after asking, so the answer is not said over a clip.
const _timeToAnswer = Duration(seconds: 4);

/// How long a take held back as a command waits for the listener to act on it.
const _listenerGrace = Duration(seconds: 1);

/// The learner's time to make a first sound, counted from when the microphone
/// records: with Bluetooth earbuds that is well after the clip has ended.
const _timeToBegin = Duration(seconds: 7);

/// From the first sound, a learner has three times the clip to finish, and
/// never less than this.
const _leastTimeToFinish = Duration(seconds: 10);

/// Levels are ignored this long after the microphone starts.
const _micSettles = Duration(milliseconds: 250);

/// The microphone reports levels this often, so the next one after the turn
/// tone can still hold its end.
const _levelInterval = Duration(milliseconds: 100);

/// How long the learner has to say a [clip] when nothing listens for them.
Duration repeatGap(Duration clip) {
  const least = Duration(seconds: 5);
  final gap = clip * 2 + const Duration(seconds: 2);
  return gap > least ? gap : least;
}

const _pressSkipPrompt = 'Not mastered yet. Press next again to skip.';

/// Spoken when a said "next" is held back by the gate; the wake word is kept
/// away from "next" for the same reason as in [stopPrompt].
const spokenSkipPrompt = 'Not mastered yet. To skip, say next again after Coach.';

/// Plays one sentence on a loop until a command moves on or, with scoring, an
/// attempt passes it. Repeat restarts the sentence, next and back move one
/// sentence, each announced by a spoken cue.
class SessionEngine implements SessionView {
  SessionEngine({
    required this.pack,
    required this.player,
    required this.speaker,
    required this.store,
    this.scoring,
    this.tones,
    this.log,
    this.trailingSilence = const Duration(milliseconds: 1500),
  });

  final Pack pack;
  final ClipPlayer player;
  final CueSpeaker speaker;
  final ProgressStore store;

  /// Null for a plain looping session; otherwise each attempt is recorded and
  /// scored and a sentence must be passed, or skipped by a confirmed second
  /// press of next, before the session moves on.
  final Scoring? scoring;

  /// Sounds the start of each recorded turn, and ahead of the answer to a
  /// spoken command; earbud presses are answered without them.
  final CueTones? tones;
  final void Function(String)? log;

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
  SessionPhase _phase = SessionPhase.listen;
  AttemptResult? _result;
  bool _finished = false;
  String? _note;
  final _heard = <int>{};
  final _passedNow = <String>{};
  final _skippedNow = <String>{};
  final _unclear = <String>[];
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
  int _actions = 0;

  @override
  String get sentence => current.text;

  @override
  bool get paused => !_playing;

  @override
  int get actions => _actions;

  Sentence get current => pack.sentences[_index];
  SessionState get state {
    final phase = _playing ? _phase : SessionPhase.paused;
    return SessionState(
      index: _index,
      playing: _playing,
      loops: _loops,
      phase: phase,
      result: phase == SessionPhase.score ? _result : null,
      finished: _finished,
    );
  }

  SessionSummary get summary {
    String? hardest;
    var most = 0;
    for (final word in _unclear) {
      final n = _unclear.where((w) => w == word).length;
      if (n >= most) {
        most = n;
        hardest = word;
      }
    }
    return SessionSummary(
      scored: _scoringOn,
      passed: _passedNow.length,
      practised: _heard.length,
      skipped: _skippedNow.difference(_passedNow).length,
      hardestWord: hardest,
    );
  }

  /// Says [text] before the next play, so it cuts off no cue and cannot be
  /// recorded as part of an attempt.
  void announce(String text) => _note = text;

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

  /// [spoken] answers with a tone and words, for a learner who is using their
  /// voice and cannot otherwise tell that they were heard.
  Future<void> repeat({bool spoken = false}) async {
    _actions++;
    _log('repeat index=$_index');
    final command = await _halt();
    _loops = 0;
    _begin(command, spoken ? 'Again.' : null, tone: _heardTone(spoken));
  }

  /// [spoken] also words the refusal for a learner who is using their voice.
  Future<void> next({bool spoken = false}) async {
    _actions++;
    final tone = _heardTone(spoken);
    var lead = spoken ? 'Next. ' : '';
    final confirmed = _skipPending;
    final command = await _halt();
    if (_locked) {
      if (!confirmed) {
        _log('next refused index=$_index not mastered');
        // Armed after _begin, which clears the flag for every other way of
        // starting.
        final prompt = spoken ? spokenSkipPrompt : _pressSkipPrompt;
        if (_begin(command, prompt, tone: tone)) {
          _skipPending = true;
        }
        return;
      }
      _skippedNow.add(current.id);
      await _remember(current, Mastery.skipped);
      _log('skip index=$_index');
      if (spoken) lead = 'Skipped. ';
    }
    if (_index < pack.sentences.length - 1) {
      _practised.add(_index);
      await _move(command, _index + 1, 'next', lead: lead, tone: tone);
    } else if (!_scoringOn ||
        !await _revisit(command, lead: lead, tone: tone)) {
      _log('next blocked at last index=$_index');
      _begin(command, 'Last sentence.', tone: tone);
    }
  }

  /// Gives up on the current sentence and moves on, without counting it as
  /// practised. Saying "skip" is deliberate, so unlike [next] on an unpassed
  /// sentence it needs no second time; with scoring the sentence is recorded as
  /// skipped and comes back at the end of the pack.
  Future<void> skip() async {
    _actions++;
    // Only a voice skips.
    final tone = _heardTone(true);
    final command = await _halt();
    final last = _index == pack.sentences.length - 1;
    if (last && !_scoringOn) {
      _log('skip blocked at last index=$_index');
      _begin(command, 'Last sentence.', tone: tone);
      return;
    }
    _skippedNow.add(current.id);
    if (_locked) await _remember(current, Mastery.skipped);
    _log('skip index=$_index');
    const lead = 'Skipped. ';
    if (!last) {
      await _move(command, _index + 1, 'next', lead: lead, tone: tone);
    } else if (!await _revisit(command, lead: lead, tone: tone)) {
      _begin(command, 'Last sentence.', tone: tone);
    }
  }

  /// Says where the learner is, then carries on with the same sentence.
  Future<void> whereAmI() async {
    _actions++;
    _log('where index=$_index');
    final command = await _halt();
    _begin(
      command,
      'Sentence ${_index + 1} of ${pack.sentences.length}, '
      '${pack.title}.',
      tone: _heardTone(true),
    );
  }

  /// Says how far the learner is, then carries on with the same sentence. With
  /// scoring that is the sentences passed and skipped; without, what was
  /// practised.
  Future<void> howAmIDoing() async {
    _actions++;
    _log('progress index=$_index');
    final command = await _halt();
    _begin(
      command,
      _scoringOn ? _scoreReport() : _practiceReport(),
      tone: _heardTone(true),
    );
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

  Future<void> back({bool spoken = false}) async {
    _actions++;
    final tone = _heardTone(spoken);
    final command = await _halt();
    if (_index == 0) {
      _log('back blocked at first index=$_index');
      _begin(command, 'First sentence.', tone: tone);
      return;
    }
    await _move(
      command,
      _index - 1,
      'back',
      lead: spoken ? 'Back. ' : '',
      tone: tone,
    );
  }

  Future<void> pause() async {
    _actions++;
    _stopAsked = false;
    _log('pause index=$_index');
    await _halt();
    _emit();
  }

  /// Pauses and says so, for a spoken command: without a cue the learner
  /// cannot tell that the pause was heard.
  Future<void> pauseWithCue() async {
    await pause();
    await _answerPaused('Paused.');
  }

  /// First "stop" pauses and says how to end; the second, while still paused
  /// by that first one, returns true and the caller ends the session. Playing
  /// again, however it starts, or another pause, cancels the pending stop: a
  /// clip interrupted later halts playback without a pause. A
  /// misheard "stop" then costs a pause, not the whole screen-off session.
  Future<bool> stopOrAsk() async {
    if (_stopAsked && !_playing) {
      _actions++;
      await _sound(CueTone.heard);
      return true;
    }
    await pause();
    _stopAsked = true;
    await _answerPaused(stopPrompt);
    return false;
  }

  Future<void> resume({bool spoken = false}) async {
    // A spoken "resume" while playing is answered too, from the clip's start.
    if (_playing && !spoken) return;
    _actions++;
    _log('resume index=$_index');
    final int command;
    if (_playing) {
      command = await _halt();
    } else {
      command = _generation;
      await speaker.stop();
    }
    _begin(command, spoken ? 'Going on.' : null, tone: _heardTone(spoken));
  }

  /// Something said to the app was noticed and not acted on: says so, and
  /// gives [_timeToAnswer] before the loop goes on. [hint] names the commands
  /// instead. A paused session stays paused, with any pending stop.
  Future<void> askAgain({bool hint = false}) async {
    if (_stopped) return;
    _log('ask again index=$_index hint=$hint');
    final prompt = hint ? commandsHint : askAgainPrompt;
    if (!_playing) {
      final command = _generation;
      await speaker.stop();
      await _answerPaused(prompt, tone: CueTone.notHeard, command: command);
      return;
    }
    // A miss is no command, so a refused next still waits for its second.
    final skipPending = _skipPending;
    final command = await _halt();
    if (_begin(
      command,
      prompt,
      tone: CueTone.notHeard,
      rest: hint ? Duration.zero : _timeToAnswer,
    )) {
      _skipPending = skipPending;
    }
  }

  CueTone? _heardTone(bool spoken) => spoken ? CueTone.heard : null;

  Future<void> _sound(CueTone tone) async {
    _log('tone ${tone.name}');
    await tones?.play(tone);
  }

  /// A tone and words that leave the session paused, unless another command
  /// arrives during the tone.
  Future<void> _answerPaused(
    String words, {
    CueTone tone = CueTone.heard,
    int? command,
  }) async {
    final since = command ?? _generation;
    await _sound(tone);
    if (since == _generation) await speaker.speak(words);
  }

  Future<void> stop() async {
    _actions++;
    _log('stop index=$_index');
    _stopped = true;
    await _halt();
    await _states.close();
  }

  /// A move takes effect even when a later command has arrived, so every press
  /// of next counts; only the playing is left to the later command.
  Future<void> _move(
    int command,
    int to,
    String why, {
    String lead = '',
    CueTone? tone,
    AttemptResult? result,
  }) async {
    _index = to;
    _loops = 0;
    await store.saveIndex(pack.id, _index);
    _log('$why index=$_index');
    _begin(command, '${lead}Sentence ${_index + 1}.',
        tone: tone, result: result);
  }

  /// Goes back to the first skipped sentence; false when none is left.
  Future<bool> _revisit(
    int command, {
    String lead = '',
    CueTone? tone,
    AttemptResult? result,
  }) async {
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
      tone: tone,
      result: result,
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
  bool _begin(
    int command,
    String? cue, {
    CueTone? tone,
    Duration rest = Duration.zero,
    AttemptResult? result,
  }) {
    if (_stopped || command != _generation) {
      _emit();
      return false;
    }
    final generation = ++_generation;
    _skipPending = false;
    _stopAsked = false;
    _playing = true;
    _finished = false;
    _result = result;
    _phase = result == null ? SessionPhase.listen : SessionPhase.score;
    _emit();
    unawaited(_run(generation, cue, tone, rest));
    return true;
  }

  Future<void> _run(
    int generation,
    String? cue,
    CueTone? tone,
    Duration rest,
  ) async {
    bool live() => generation == _generation;
    if (tone != null) {
      await _sound(tone);
      if (!live()) return;
    }
    if (cue != null) {
      _log('cue "$cue"');
      await speaker.speak(cue);
      if (live()) _log('cue spoken "$cue"');
    }
    if (rest > Duration.zero && live()) await Future<void>.delayed(rest);
    while (live()) {
      final note = _note;
      if (note != null) {
        _note = null;
        await speaker.speak(note);
        if (!live()) return;
      }
      _setPhase(SessionPhase.listen);
      final sentence = current;
      final completed = await player.play(pack, sentence);
      if (!live()) return;
      if (!completed) {
        // Replaying after an interruption would sound out of the phone
        // speaker; wait for the learner to resume instead.
        _log('interrupted index=$_index');
        _actions++;
        _generation++;
        _playing = false;
        _emit();
        await _releaseMic();
        return;
      }
      _loops++;
      _totalLoops++;
      _heard.add(_index);
      _log('loop index=$_index loops=$_loops ms=${sentence.durationMs}');
      _emit();
      if (_scoringOn) {
        if (await _attempt(generation, sentence)) return;
      } else {
        _setPhase(SessionPhase.yourTurn);
        await Future<void>.delayed(
          repeatGap(Duration(milliseconds: sentence.durationMs)),
        );
      }
    }
  }

  /// Completes when the learner has been quiet for [trailingSilence] after
  /// speaking, when [_timeToBegin] passes with no speech, or [timeToFinish]
  /// after their first sound. Nothing heard before [ready] completes counts.
  /// The result says whether there was any speech.
  Future<bool> _listen(
    Stream<bool> voice,
    Duration timeToFinish,
    Future<void> ready,
  ) {
    final done = Completer<bool>();
    var deaf = true;
    var spoke = false;
    Timer? quiet;
    Timer? tooLong;
    late final Timer noSpeech;
    late final StreamSubscription<bool> sub;
    void finish() {
      if (done.isCompleted) return;
      quiet?.cancel();
      tooLong?.cancel();
      noSpeech.cancel();
      sub.cancel();
      done.complete(spoke);
    }

    unawaited(ready.then((_) => deaf = false));
    sub = voice.listen((loud) {
      if (!loud || deaf) return;
      if (!spoke) {
        spoke = true;
        noSpeech.cancel();
        tooLong = Timer(timeToFinish, finish);
      }
      quiet?.cancel();
      quiet = Timer(trailingSilence, finish);
    });
    noSpeech = Timer(_timeToBegin, finish);
    return done.future;
  }

  /// Records the learner, scores it and speaks the result. The recording ends
  /// as [_listen] says; one with no speech in it is not scored. Returns true
  /// when this loop is over: the sentence was passed and the session moved on,
  /// or the loop was superseded.
  Future<bool> _attempt(int generation, Sentence sentence) async {
    bool live() => generation == _generation;
    final s = scoring!;
    final clip = Duration(milliseconds: sentence.durationMs);
    try {
      await s.recorder.start();
    } on Object catch (e) {
      _log('recorder unavailable: ${e.runtimeType}');
      if (!live()) return true;
      _scoringOn = false;
      await _releaseMic();
      if (!live()) return true;
      await speaker.speak('The microphone is not available. Scoring is off.');
      if (!live()) return true;
      _setPhase(SessionPhase.yourTurn);
      await Future<void>.delayed(repeatGap(clip));
      return !live();
    }
    // A command that arrived while the microphone was still opening found
    // nothing to cancel.
    if (!live()) {
      await s.recorder.cancel();
      return true;
    }
    _log('attempt recording index=$_index');
    _setPhase(SessionPhase.yourTurn);
    // Played once the microphone records, so nothing said after it is lost.
    // It can reach the microphone itself, so it must not count as speech.
    final tone = _sound(CueTone.yourTurn);
    final spoke = await _listen(
      s.recorder.voice,
      clip * 3 > _leastTimeToFinish ? clip * 3 : _leastTimeToFinish,
      Future.wait([
        Future<void>.delayed(_micSettles),
        tone.then((_) => Future<void>.delayed(_levelInterval)),
      ]),
    );
    if (!live()) return true;
    _setPhase(SessionPhase.checking);
    AttemptScore score;
    try {
      final wav = await s.recorder.stop();
      if (!live()) return true;
      _log('attempt recorded index=$_index bytes=${wav?.length ?? 0}');
      if (!spoke || wav == null) throw const AttemptNotHeard();
      final held = await s.holdsCommand?.call(wav, sentence) ?? false;
      if (!live()) return true;
      if (held) {
        _log('take held back, said to the app index=$_index');
        // The listener hears it too, and its command supersedes this loop.
        await Future<void>.delayed(_listenerGrace);
        if (live()) await askAgain();
        return true;
      }
      score = await s.scorer.score(sentence, wav);
    } on AttemptNotHeard {
      _log('attempt not heard index=$_index');
      if (live()) {
        _setPhase(SessionPhase.listen);
        await speaker.speak('I did not hear you. Try again.');
      }
      return !live();
    } on Object catch (e) {
      _log('score failed: ${e.runtimeType}');
      if (live()) {
        _setPhase(SessionPhase.listen);
        await speaker.speak('Could not score that attempt.');
      }
      return !live();
    }
    if (!live()) return true;
    final overall = score.overall;
    _scores[sentence.id] = overall;
    _log('scored index=$_index overall=$overall v=${score.vocabulary} '
        'p=${score.pronunciation} f=${score.fluency}');
    final passed = overall >= s.passScore;
    final result = AttemptResult(
      index: _index,
      score: overall,
      passed: passed,
      unclearWord: passed ? null : score.weakestWord,
    );
    _result = result;
    _setPhase(SessionPhase.score);
    if (!passed) {
      final word = score.weakestWord;
      if (word != null) _unclear.add(word);
      await speaker.speak(
        'Score $overall. '
        '${word != null ? 'The word $word was unclear.' : 'Work on ${score.weakest}.'}'
        ' Try again.',
      );
      return !live();
    }
    _passedNow.add(sentence.id);
    await _remember(sentence, Mastery.mastered);
    if (!live()) return true;
    final lead = 'Score $overall. Passed. ';
    final ahead = _firstUnmasteredAfter(_index);
    if (ahead != null) {
      await _move(generation, ahead, 'passed', lead: lead, result: result);
      return true;
    }
    // The end of the pack: go back for the sentences that were skipped.
    if (await _revisit(generation, lead: lead, result: result)) return true;
    _log('pack finished index=$_index');
    final finished = ++_generation;
    _playing = false;
    _finished = true;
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

  void _setPhase(SessionPhase phase) {
    if (_phase == phase) return;
    _phase = phase;
    _emit();
  }

  void _emit() {
    if (!_states.isClosed) _states.add(state);
  }

  void _log(String message) => log?.call(message);
}
