import 'dart:async';

import 'package:clock/clock.dart';

import '../pack/pack.dart';
import '../scoring/wav.dart';
import 'ports.dart';

/// What the session is doing, for the screen. [youSaid] is the learner's own
/// try being played back.
enum SessionPhase { meaning, listen, yourTurn, checking, score, youSaid, paused }

/// The marks of the attempt just scored.
class AttemptResult {
  const AttemptResult({
    required this.index,
    required this.score,
    required this.passed,
    this.unclearWord,
    this.item,
  });

  /// What was scored; with [index] it may no longer be the current one.
  final PracticeItem? item;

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
    this.backTomorrow = 0,
  });

  /// Sentences practised in this session that come back tomorrow.
  final int backTomorrow;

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
    this.item,
    this.isNew = false,
    this.timeLeft,
    this.over = false,
    this.meaning,
    this.slow = false,
    this.warmUp = false,
    this.scoringOff,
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

  /// The sentence at [index].
  final PracticeItem? item;

  /// Whether [item] had never been practised when this session reached it.
  final bool isNew;

  /// What is left of a timed session; null without a time limit.
  final Duration? timeLeft;

  /// A timed session ran out of time or sentences: the caller ends it.
  final bool over;

  /// The meaning of the sentence on show (the scored one while [phase] is
  /// [SessionPhase.score], else [item]), once it is known.
  final String? meaning;

  /// The clip now playing, in [SessionPhase.listen], is slowed down.
  final bool slow;

  /// The turn after a new sentence's slow play, which is never scored.
  final bool warmUp;
  /// Why OpenRouter's refusal turned scoring off for the rest of the session.
  final String? scoringOff;
}

/// The speed of the slow play, at which the pitch stays the same.
const slowSpeed = 0.75;

/// A meaning that takes longer than this is left out, so that the session
/// never waits on the translator.
const _meaningWait = Duration(seconds: 5);

/// Whole minutes left, as said and shown; never 0 while something is left.
int minutesLeft(Duration left) =>
    left <= Duration.zero ? 0 : (left.inSeconds / 60).ceil().clamp(1, 1 << 30);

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

/// What the learner hears when an attempt got no score: the cause, then what
/// to do about it. As in [stopPrompt], the wake word is never said.
String scoringProblemPrompt(ScoringProblem problem) => switch (problem) {
      ScoringProblem.keyRefused => 'OpenRouter refused your key, so scoring is '
          'off. Practice goes on without marks. To fix it, check the key at '
          'openrouter.ai, then stop and enter it in Settings.',
      ScoringProblem.noCredit => 'Your OpenRouter credit or spending limit has '
          'run out, so scoring is off. Practice goes on without marks. Add '
          'credit or raise the limit at openrouter.ai, then stop and start '
          'again.',
      ScoringProblem.modelRefused => 'OpenRouter would not run the scoring '
          'model, so scoring is off. Practice goes on without marks. The app '
          'may need an update.',
      ScoringProblem.unreachable => 'No connection to OpenRouter, so that '
          'attempt was not scored. Check your internet connection.',
      ScoringProblem.busy => 'OpenRouter is busy, so that attempt was not '
          'scored. Try again in a moment.',
      ScoringProblem.unusable => 'Could not score that attempt.',
    };

/// Plays one sentence on a loop until a command moves on or, with scoring, an
/// attempt passes it. Repeat restarts the sentence, next and back move one
/// sentence, each announced by a spoken cue. A missed attempt, or with
/// [SessionEngine.hearYourself] every turn, is played back before the sentence
/// plays again.
///
/// It runs either one pack in order, resuming where it was left, or a timed
/// session over a list of sentences, in which each must be passed again and a
/// skipped one is left for tomorrow.
class SessionEngine implements SessionView {
  SessionEngine({
    required Pack pack,
    required this.player,
    required this.speaker,
    required this.store,
    this.scoring,
    this.hearYourself,
    this.ears,
    this.practice,
    this.tones,
    this.meanings,
    this.slowFirst = false,
    this.log,
    this.trailingSilence = const Duration(milliseconds: 1500),
  }) : length = null,
       _items = [for (final s in pack.sentences) PracticeItem(pack, s)];

  /// A session that ends with the sentence in progress once [length] of
  /// playing time has passed, or when [items] run out.
  SessionEngine.timed({
    required List<PracticeItem> items,
    required Duration this.length,
    required this.player,
    required this.speaker,
    required this.store,
    this.scoring,
    this.hearYourself,
    this.ears,
    this.practice,
    this.tones,
    this.meanings,
    this.slowFirst = false,
    this.log,
    this.trailingSilence = const Duration(milliseconds: 1500),
  }) : assert(items.isNotEmpty),
       _items = List.of(items);

  final List<PracticeItem> _items;

  /// How long a timed session runs, pauses left out; null for a pack run.
  final Duration? length;

  final ClipPlayer player;
  final CueSpeaker speaker;
  final ProgressStore store;

  /// Null for a plain looping session; otherwise each attempt is recorded and
  /// scored and a sentence must be passed, or skipped by a confirmed second
  /// press of next, before the session moves on.
  final Scoring? scoring;

  /// Set for the practice that needs no key: each turn is recorded and played
  /// back, and nothing marks it. Never set with [scoring].
  final AttemptRecorder? hearYourself;

  /// Null where nothing listens for commands.
  final TryEars? ears;

  /// Null where nothing is kept about what was practised.
  final PracticeLog? practice;

  /// Sounds the start of each recorded turn, and ahead of the answer to a
  /// spoken command; earbud presses are answered without them.
  final CueTones? tones;

  /// Null when the learner asked for no meanings.
  final Meanings? meanings;

  /// Whether a new sentence is first played slowly, with a turn to say it.
  final bool slowFirst;
  final void Function(String)? log;

  /// A recorded turn ends this long after the learner's last sound, so a slow
  /// speaker is not cut off mid-sentence.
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

  /// Runs while the session plays.
  late final Stopwatch _time = clock.stopwatch();

  /// The clip just heard and when its play began, until the learner's turn on
  /// it is over and it is logged.
  ({PracticeItem item, Duration from})? _round;

  /// Sentences something was logged about, for the summary.
  final _touched = <String, PracticeItem>{};

  /// Sentences that were new when this session reached them.
  final _fresh = <String>{};

  /// New sentences whose introduction has run to its end. One that was cut
  /// short starts over.
  final _introduced = <String>{};

  final _asked = <String, Future<String?>>{};
  final _known = <String, String>{};
  bool _toldAboutMeanings = false;

  /// Misses in a row on the current sentence.
  int _misses = 0;

  /// The next play of the current sentence is preceded by a slow one.
  bool _slowAgain = false;
  bool _slow = false;
  bool _warmUp = false;

  /// The timed session has run out; no command may start it again.
  bool _ended = false;
  bool _over = false;

  /// False once the microphone proved unusable, so the session carries on as
  /// a plain loop instead of gating on scores it can never get.
  /// False once the microphone proved unusable or scoring was refused for
  /// good, so the session carries on as a plain loop instead of gating on
  /// scores it can never get.
  bool _scoringOn = false;
  String? _scoringOff;

  /// A command cuts speech off, so the refusal stays owed until it has been
  /// said to the end.
  bool _refusalOwed = false;

  /// [_scoringOn], for [hearYourself].
  bool _hearingOn = false;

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
  PracticeItem get item => _items[_index];
  Pack get pack => item.pack;
  Sentence get current => item.sentence;
  bool get _timed => length != null;
  bool get _last => _index == _items.length - 1;

  /// Playing time so far.
  Duration get practised => _time.elapsed;

  Duration? get _timeLeft {
    final limit = length;
    if (limit == null) return null;
    final left = limit - _time.elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  bool get _timeUp => _timeLeft == Duration.zero;

  int _actions = 0;

  @override
  String get sentence => current.text;

  @override
  bool get paused => !_playing;

  @override
  int get actions => _actions;

  SessionState get state {
    final phase = _playing ? _phase : SessionPhase.paused;
    return SessionState(
      index: _index,
      playing: _playing,
      loops: _loops,
      phase: phase,
      result: phase == SessionPhase.score ? _result : null,
      finished: _finished,
      item: item,
      isNew: _fresh.contains(item.key),
      timeLeft: _timeLeft,
      over: _over,
      meaning:
          _known[(phase == SessionPhase.score ? _result?.item : null)?.key ??
              item.key],
      slow: phase == SessionPhase.listen && _slow,
      warmUp: phase == SessionPhase.yourTurn && _warmUp,
      scoringOff: _scoringOff,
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
      // A refusal part-way leaves the passes before it standing.
      scored: _scoringOn || _scores.isNotEmpty,
      passed: _passedNow.length,
      practised: _heard.length,
      skipped: _skippedNow.difference(_passedNow).length,
      hardestWord: hardest,
      backTomorrow:
          _touched.values
              .where((i) => practice?.backTomorrow(i) ?? false)
              .length,
    );
  }

  /// Says [text] before the next play, so it cuts off no cue and cannot be
  /// recorded as part of an attempt.
  void announce(String text) => _note = text;

  /// A pack run resumes at the saved sentence; a timed session starts at the
  /// head of its list.
  Future<void> start() async {
    final command = _generation;
    _scoringOn = scoring != null;
    _hearingOn = hearYourself != null;
    if (_timed) {
      _markNew();
      final minutes = length!.inMinutes;
      _log('start timed ready=${_items.length} minutes=$minutes '
          'scoring=$_scoringOn');
      _begin(
        command,
        'Starting. $minutes minutes. Sentence 1.'
        '${_scoringOn ? ' Scoring is on.' : ''}',
      );
      return;
    }
    final saved = await store.loadIndex(pack.id);
    _index = (saved ?? 0).clamp(0, _items.length - 1);
    await store.saveLastPackId(pack.id);
    final resumed = saved != null && saved > 0;
    if (scoring != null) _mastery = await scoring!.mastery.load(pack.id);
    _markNew();
    _log('start pack=${pack.id} index=$_index resumed=$resumed '
        'scoring=$_scoringOn');
    _begin(
      command,
      '${resumed ? 'Resuming' : 'Starting'}. '
      'Sentence ${_index + 1} of ${_items.length}.'
      '${_scoringOn ? ' Scoring is on.' : ''}',
    );
  }

  /// [spoken] answers with a tone and words, for a learner who is using their
  /// voice and cannot otherwise tell that they were heard.
  Future<void> repeat({bool spoken = false}) async {
    if (_ended) return;
    _actions++;
    _log('repeat index=$_index');
    final command = await _halt();
    _loops = 0;
    _begin(command, spoken ? 'Again.' : null, tone: _heardTone(spoken));
  }

  /// [spoken] also words the refusal for a learner who is using their voice.
  /// Without scoring, moving on after a full play counts as a pass.
  Future<void> next({bool spoken = false}) async {
    if (_ended) return;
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
      await _skipCurrent();
      if (spoken) lead = 'Skipped. ';
    } else if (!_scoringOn && _heard.contains(_index)) {
      _pass();
    }
    if (!_last) {
      _practised.add(_index);
      await _move(command, _index + 1, 'next', lead: lead, tone: tone);
    } else if (_timed && (_scoringOn || _heard.contains(_index))) {
      await _finish(command, lead, tone);
    } else if (_timed ||
        !_scoringOn ||
        !await _revisit(command, lead: lead, tone: tone)) {
      _log('next blocked at last index=$_index');
      _begin(command, 'Last sentence.', tone: tone);
    }
  }

  /// Gives up on the current sentence and moves on, without counting it as
  /// practised. Saying "skip" is deliberate, so unlike [next] on an unpassed
  /// sentence it needs no second time. A pack run with scoring comes back to
  /// it at the end; a timed session leaves it for tomorrow.
  Future<void> skip() async {
    if (_ended) return;
    _actions++;
    // Only a voice skips.
    final tone = _heardTone(true);
    final command = await _halt();
    if (_last && !_timed && !_scoringOn) {
      _log('skip blocked at last index=$_index');
      _begin(command, 'Last sentence.', tone: tone);
      return;
    }
    await _skipCurrent();
    const lead = 'Skipped. ';
    if (!_last) {
      await _move(command, _index + 1, 'next', lead: lead, tone: tone);
    } else if (_timed) {
      await _finish(command, lead, tone);
    } else if (!await _revisit(command, lead: lead, tone: tone)) {
      _begin(command, 'Last sentence.', tone: tone);
    }
  }

  Future<void> _skipCurrent() async {
    _log('skip index=$_index id=${item.key}');
    _skippedNow.add(item.key);
    _touched[item.key] = item;
    unawaited(practice?.skipped(item));
    if (_locked) await _remember(item, Mastery.skipped);
  }

  void _pass() {
    _log('pass index=$_index id=${item.key}');
    _passedNow.add(item.key);
    _touched[item.key] = item;
    unawaited(practice?.passed(item));
  }

  /// Says where the learner is, then carries on with the same sentence.
  Future<void> whereAmI() async {
    if (_ended) return;
    _actions++;
    _log('where index=$_index');
    final command = await _halt();
    _begin(
      command,
      _timed
          ? 'Sentence ${_index + 1}, ${pack.title}. ${_leftReport()}'
          : 'Sentence ${_index + 1} of ${_items.length}, ${pack.title}.',
      tone: _heardTone(true),
    );
  }

  /// Says how far the learner is, then carries on with the same sentence. With
  /// scoring that is the sentences passed and skipped; without, what was
  /// practised.
  Future<void> howAmIDoing() async {
    if (_ended) return;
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
    final score = _scores[item.key];
    final passed =
        _timed
            ? _passedNow.contains(item.key)
            : _mastery[current.id] == Mastery.mastered;
    final here = score != null
        ? 'Your last score on this sentence was $score.'
        : passed
            ? 'You have passed this sentence.'
            : 'No score yet for this sentence.';
    if (_timed) {
      return '${_passedNow.length} passed, '
          '${_skippedNow.difference(_passedNow).length} skipped. $here '
          '${_leftReport()}';
    }
    return '${count(Mastery.mastered)} of ${_items.length} sentences '
        'passed, ${count(Mastery.skipped)} skipped. $here';
  }

  String _practiceReport() {
    final plays =
        '$_loops ${_loops == 1 ? 'play' : 'plays'} of this sentence, '
        '$_totalLoops in this session.';
    return _timed
        ? '${_passedNow.length} passed. $plays ${_leftReport()}'
        : '${_practised.length} of ${_items.length} sentences practised. '
            '$plays';
  }

  String _leftReport() {
    final minutes = minutesLeft(_timeLeft!);
    return '$minutes ${minutes == 1 ? 'minute' : 'minutes'} left.';
  }

  Future<void> back({bool spoken = false}) async {
    if (_ended) return;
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
    if (_ended) return;
    _actions++;
    _stopAsked = false;
    _log('pause index=$_index');
    await _halt();
    _emit();
  }

  /// Pauses and says so, for a spoken command: without a cue the learner
  /// cannot tell that the pause was heard.
  Future<void> pauseWithCue() async {
    if (_ended) return;
    await pause();
    await _answerPaused('Paused.');
  }

  /// First "stop" pauses and says how to end; the second, while still paused
  /// by that first one, returns true and the caller ends the session. Playing
  /// again, however it starts, or another pause, cancels the pending stop: a
  /// clip interrupted later halts playback without a pause. A
  /// misheard "stop" then costs a pause, not the whole screen-off session.
  Future<bool> stopOrAsk() async {
    if (_ended) return false;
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
    if (_ended) return;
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
    if (_stopped || _ended) return;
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
    // Out of time, no new sentence is started.
    if (_timed && _timeUp) {
      await _finish(command, lead, tone);
      return;
    }
    _index = to;
    _loops = 0;
    _misses = 0;
    _slowAgain = false;
    _markNew();
    if (!_timed) await store.saveIndex(pack.id, _index);
    _log('$why index=$_index');
    _begin(command, '${lead}Sentence ${_index + 1}.',
        tone: tone, result: result);
  }

  void _markNew() {
    if (practice?.isNew(item) ?? false) _fresh.add(item.key);
  }

  /// Ends a timed session: says [lead], the last verdict, then publishes
  /// [SessionState.over] for the caller to say the result.
  Future<void> _finish(int command, [String lead = '', CueTone? tone]) async {
    if (_stopped || command != _generation) {
      _emit();
      return;
    }
    _log('session over index=$_index timeUp=$_timeUp');
    _ended = true;
    _finished = true;
    _generation++;
    _time.stop();
    await _releaseMic();
    if (tone != null) await _sound(tone);
    if (lead.isNotEmpty) await speaker.speak(lead.trim());
    if (_stopped) return;
    _playing = false;
    _over = true;
    _emit();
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
  /// A timed session asks for the pass again, however often it was passed.
  bool get _locked =>
      _scoringOn &&
      (_timed
          ? !_passedNow.contains(item.key)
          : _mastery[current.id] != Mastery.mastered);

  Future<void> _remember(PracticeItem item, Mastery mastery) async {
    final id = item.sentence.id;
    // The map is one pack's, and only a pack run reads it.
    if (!_timed && _mastery[id] != Mastery.mastered) _mastery[id] = mastery;
    await scoring!.mastery.save(item.pack.id, id, mastery);
  }

  /// Silences everything and returns this command's number, for [_begin] to
  /// check after the waits.
  Future<int> _halt() async {
    final command = ++_generation;
    _playing = false;
    _skipPending = false;
    _time.stop();
    _closeRound();
    await player.stop();
    await _releaseMic();
    await speaker.stop();
    return command;
  }

  /// Discards any take and lets go of the earbuds' call link, which outlasts a
  /// finished take. Due after every take, before anything plays, and whenever
  /// the session stops playing.
  Future<void> _releaseMic() async {
    try {
      await (scoring?.recorder ?? hearYourself)?.cancel();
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
    _time.start();
    _finished = false;
    _result = result;
    _phase = result == null ? SessionPhase.listen : SessionPhase.score;
    _slow = false;
    _warmUp = false;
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
      final refusal = _scoringOff;
      if (_refusalOwed && refusal != null) {
        _setPhase(SessionPhase.listen);
        _log('cue "$refusal"');
        await speaker.speak(refusal);
        if (!live()) return;
        _log('cue spoken "$refusal"');
        _refusalOwed = false;
      }
      final note = _note;
      if (note != null) {
        _note = null;
        await speaker.speak(note);
        if (!live()) return;
      }
      if (_needsIntroduction) {
        if (!await _introduce(generation)) return;
        continue;
      }
      // A meaning already saved shows on the screen; only a new sentence has
      // it said.
      unawaited(_meaningOf(item));
      if (_slowAgain) {
        if (!await _playClip(generation, item, speed: slowSpeed)) return;
        _slowAgain = false;
      }
      final played = item;
      final sentence = played.sentence;
      final from = _time.elapsed;
      if (!await _playClip(generation, played)) return;
      _loops++;
      _totalLoops++;
      _heard.add(_index);
      _round = (item: played, from: from);
      _log('loop index=$_index loops=$_loops ms=${sentence.durationMs}');
      _emit();
      final recorder =
          _scoringOn
              ? scoring!.recorder
              : _hearingOn
              ? hearYourself
              : null;
      if (recorder != null) {
        if (await _attempt(generation, recorder, sentence)) return;
      } else {
        _setPhase(SessionPhase.yourTurn);
        await Future<void>.delayed(
          repeatGap(Duration(milliseconds: sentence.durationMs)),
        );
        if (!live()) return;
        _closeRound();
      }
      if (_timeUp) {
        await _finish(generation);
        return;
      }
    }
  }

  /// Plays [played] once; false when this run is over, because a command came
  /// or the system took playback away.
  Future<bool> _playClip(
    int generation,
    PracticeItem played, {
    double speed = 1,
  }) async {
    final slow = speed < 1;
    _setPhase(SessionPhase.listen, slow: slow);
    if (slow) _log('slow index=$_index');
    final completed = await player.play(
      played.pack,
      played.sentence,
      speed: speed,
    );
    return _playedThrough(generation, completed);
  }

  /// Whether this run goes on after a playback.
  Future<bool> _playedThrough(int generation, bool completed) async {
    if (generation != _generation) return false;
    if (completed) return true;
    // Replaying after an interruption would sound out of the phone speaker;
    // wait for the learner to resume instead.
    _log('interrupted index=$_index');
    _actions++;
    _generation++;
    _playing = false;
    _time.stop();
    // A turn taken before the interruption still counts, and resume opens a
    // new round over this one.
    _closeRound();
    _emit();
    await _releaseMic();
    return false;
  }

  /// Plays the learner's try back; false when this run is over.
  Future<bool> _playTry(int generation, List<int> wav) async {
    bool live() => generation == _generation;
    _setPhase(SessionPhase.youSaid);
    _log('your try index=$_index');
    final bool completed;
    try {
      await ears?.cover();
      if (!live()) return false;
      completed = await player.playRecording(wav);
    } on Object catch (e) {
      // The try is only for comparison: the session goes on without it.
      _log('try not played: ${e.runtimeType}');
      return live();
    } finally {
      ears?.uncover();
    }
    return _playedThrough(generation, completed);
  }

  /// The try, then the original to compare it with. The next loop plays that
  /// original; a session out of time has no next loop, so it is played here.
  /// False when this run is over.
  Future<bool> _compare(int generation, List<int> wav) async {
    final played = item;
    if (!await _playTry(generation, wav)) return false;
    if (!_timeUp) return true;
    return _playClip(generation, played);
  }

  bool get _needsIntroduction =>
      (meanings != null || slowFirst) &&
      _fresh.contains(item.key) &&
      !_introduced.contains(item.key);

  /// A new sentence: a cue, its meaning, then a slow play and a turn that is
  /// neither recorded nor scored. False when a command or an interruption cut
  /// it short.
  Future<bool> _introduce(int generation) async {
    bool live() => generation == _generation;
    final introduced = item;
    _log('new index=$_index id=${introduced.key}');
    _setPhase(SessionPhase.listen);
    await speaker.speak('New sentence.');
    if (!live()) return false;
    final meanings = this.meanings;
    if (meanings != null) {
      final meaning = await _meaningOf(introduced);
      if (!live()) return false;
      if (meaning != null && await meanings.hasVoice()) {
        if (!live()) return false;
        _setPhase(SessionPhase.meaning);
        _log('meaning index=$_index');
        await speaker.speak(meaning, language: meanings.language);
      } else if (live() && !_toldAboutMeanings) {
        _toldAboutMeanings = true;
        await speaker.speak(
          meaning == null ? meanings.missingNotice : meanings.silentNotice,
        );
      }
      if (!live()) return false;
    }
    if (slowFirst) {
      if (!await _playClip(generation, introduced, speed: slowSpeed)) {
        return false;
      }
      _setPhase(SessionPhase.yourTurn, warmUp: true);
      await Future<void>.delayed(
        repeatGap(Duration(milliseconds: introduced.sentence.durationMs)),
      );
      if (!live()) return false;
    }
    _introduced.add(introduced.key);
    return true;
  }

  /// Asks for a meaning once; one that could not be had is asked for again.
  Future<String?> _meaningOf(PracticeItem item) {
    final meanings = this.meanings;
    if (meanings == null) return Future.value();
    final key = item.key;
    return _asked[key] ??= () async {
      String? meaning;
      try {
        meaning = await meanings.of(item).timeout(_meaningWait);
      } on Object catch (e) {
        _log('meaning failed: ${e.runtimeType}');
      }
      if (meaning == null) {
        unawaited(_asked.remove(key));
      } else {
        _known[key] = meaning;
        _emit();
      }
      return meaning;
    }();
  }

  void _closeRound([AttemptScore? marks, String? unclearWord]) {
    final round = _round;
    if (round == null) return;
    _round = null;
    _touched[round.item.key] = round.item;
    unawaited(
      practice?.tried(
        round.item,
        took: _time.elapsed - round.from,
        marks: marks,
        unclearWord: unclearWord,
      ),
    );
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

  /// Records the learner's turn; then, with scoring, marks it and speaks the
  /// result, and without plays it back. The recording ends as [_listen] says;
  /// one with no speech in it is neither marked nor played. Returns true when
  /// this loop is over: the sentence was passed and the session moved on, or
  /// the loop was superseded.
  ///
  /// The take lives only in this call: it is gone once played or marked.
  Future<bool> _attempt(
    int generation,
    AttemptRecorder recorder,
    Sentence sentence,
  ) async {
    bool live() => generation == _generation;
    final s = _scoringOn ? scoring : null;
    final clip = Duration(milliseconds: sentence.durationMs);
    try {
      await recorder.start();
    } on Object catch (e) {
      _log('recorder unavailable: ${e.runtimeType}');
      if (!live()) return true;
      _scoringOn = false;
      _hearingOn = false;
      await _releaseMic();
      if (!live()) return true;
      await speaker.speak(
        'The microphone is not available. '
        '${s != null ? 'Scoring is off.' : 'Your try cannot be played back.'}',
      );
      if (!live()) return true;
      _setPhase(SessionPhase.yourTurn);
      await Future<void>.delayed(repeatGap(clip));
      if (!live()) return true;
      _closeRound();
      return false;
    }
    // A command that arrived while the microphone was still opening found
    // nothing to cancel.
    if (!live()) {
      await recorder.cancel();
      return true;
    }
    _log('attempt recording index=$_index');
    _setPhase(SessionPhase.yourTurn);
    // Played once the microphone records, so nothing said after it is lost.
    // It can reach the microphone itself, so it must not count as speech.
    final tone = _sound(CueTone.yourTurn);
    final spoke = await _listen(
      recorder.voice,
      clip * 3 > _leastTimeToFinish ? clip * 3 : _leastTimeToFinish,
      Future.wait([
        Future<void>.delayed(_micSettles),
        tone.then((_) => Future<void>.delayed(_levelInterval)),
      ]),
    );
    if (!live()) return true;
    if (s != null) _setPhase(SessionPhase.checking);
    final List<int> wav;
    AttemptScore? marks;
    try {
      final take = await recorder.stop();
      if (!live()) return true;
      // A finished take leaves the earbuds' call link up, over which the
      // verdict, the try and the next clip would sound like a phone call.
      await _releaseMic();
      if (!live()) return true;
      _log('attempt recorded index=$_index bytes=${take?.length ?? 0}');
      if (!spoke || take == null) throw const AttemptNotHeard();
      wav = take;
      final speech = s == null ? wav : speechCopy(wav);
      final held = await s?.holdsCommand?.call(speech, sentence) ?? false;
      if (!live()) return true;
      if (held) {
        _log('take held back, said to the app index=$_index');
        // The listener hears it too, and its command supersedes this loop.
        await Future<void>.delayed(_listenerGrace);
        if (live()) await askAgain();
        return true;
      }
      marks = await s?.scorer.score(sentence, speech);
    } on AttemptNotHeard {
      _log('attempt not heard index=$_index');
      if (live()) {
        _closeRound();
        _setPhase(SessionPhase.listen);
        await speaker.speak('I did not hear you. Try again.');
      }
      return !live();
    } on ScoringFailure catch (e) {
      _log('score failed: ${e.problem.name}, ${e.detail}');
      if (live()) _closeRound();
      if (e.problem.lasting) {
        // Kept even when a command has superseded this attempt: the next one
        // would be refused too.
        _scoringOn = false;
        _scoringOff = scoringProblemPrompt(e.problem);
        _refusalOwed = true;
        if (!live()) {
          _emit();
          return true;
        }
        await _releaseMic();
      } else if (live()) {
        _setPhase(SessionPhase.listen);
        await speaker.speak(scoringProblemPrompt(e.problem));
      }
      return !live();
    } on Object catch (e) {
      _log('${s != null ? 'score' : 'take'} failed: ${e.runtimeType}');
      if (live()) {
        _closeRound();
        _setPhase(SessionPhase.listen);
        await _releaseMic();
      }
      if (live()) {
        await speaker.speak(
          s != null
              ? 'Could not score that attempt.'
              : 'Could not play back that try.',
        );
      }
      return !live();
    }
    if (!live()) return true;
    final score = marks;
    if (s == null || score == null) {
      if (!await _compare(generation, wav)) return true;
      _closeRound();
      return false;
    }
    // None of the sentence's words: a command the listeners missed, or other
    // talk. It is not a try at the sentence, so it gets no score and no miss.
    if (score.vocabulary == 0) {
      _log('attempt was not the sentence index=$_index');
      _closeRound();
      _setPhase(SessionPhase.listen);
      await speaker.speak('That was not the sentence. Try again.');
      return !live();
    }
    final overall = score.overall;
    final scored = item;
    _scores[scored.key] = overall;
    _log('scored index=$_index overall=$overall v=${score.vocabulary} '
        'p=${score.pronunciation} f=${score.fluency}');
    final passed = overall >= s.passScore;
    final result = AttemptResult(
      index: _index,
      score: overall,
      passed: passed,
      unclearWord: passed ? null : score.weakestWord,
      item: scored,
    );
    _result = result;
    _closeRound(score, result.unclearWord);
    _setPhase(SessionPhase.score);
    if (!passed) {
      // The slow play comes back once, at the second miss.
      if (++_misses == 2) _slowAgain = true;
      final word = score.weakestWord;
      if (word != null) _unclear.add(word);
      await speaker.speak(
        'Score $overall. '
        '${word != null ? 'The word $word was unclear.' : 'Work on ${score.weakest}.'}'
        ' You said:',
      );
      if (!live()) return true;
      return !await _compare(generation, wav);
    }
    _misses = 0;
    _pass();
    await _remember(scored, Mastery.mastered);
    if (!live()) return true;
    final lead = 'Score $overall. Passed. ';
    final ahead = _nextOpen(_index);
    if (ahead != null) {
      await _move(generation, ahead, 'passed', lead: lead, result: result);
      return true;
    }
    if (_timed) {
      await _finish(generation, lead);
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

  /// The next sentence after [index] still to be passed.
  int? _nextOpen(int index) {
    for (var i = index + 1; i < _items.length; i++) {
      final key = _items[i].key;
      final open =
          _timed
              ? !_passedNow.contains(key) && !_skippedNow.contains(key)
              : _mastery[_items[i].sentence.id] != Mastery.mastered;
      if (open) return i;
    }
    return null;
  }

  void _setPhase(
    SessionPhase phase, {
    bool slow = false,
    bool warmUp = false,
  }) {
    if (_phase == phase && _slow == slow && _warmUp == warmUp) return;
    _phase = phase;
    _slow = slow;
    _warmUp = warmUp;
    _emit();
  }

  void _emit() {
    if (!_states.isClosed) _states.add(state);
  }

  void _log(String message) => log?.call(message);
}
