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
/// Spoken after the first stop. The wake word and "stop" are kept apart: the
/// microphone can hear the phone's own speaker, and "Coach stop" said by the
/// app would count as the second stop.
const stopPrompt = 'Paused. To end, say stop again after Coach.';

class SessionEngine {
  SessionEngine({
    required this.pack,
    required this.player,
    required this.speaker,
    required this.store,
    this.log,
    this.shadowGap = const Duration(milliseconds: 800),
  });

  final Pack pack;
  final ClipPlayer player;
  final CueSpeaker speaker;
  final ProgressStore store;
  final void Function(String)? log;

  /// Silence after each play, added to the clip's own length, so the learner
  /// can shadow the sentence before it comes round again.
  final Duration shadowGap;

  final _states = StreamController<SessionState>.broadcast();
  Stream<SessionState> get states => _states.stream;

  int _index = 0;
  int _loops = 0;
  int _totalLoops = 0;
  final _practised = <int>{};
  bool _playing = false;

  /// Bumped by every command; a loop that sees a newer value has been
  /// superseded and must not touch the player again.
  int _generation = 0;

  int get index => _index;
  bool get playing => _playing;
  bool _stopAsked = false;
  Sentence get current => pack.sentences[_index];
  SessionState get state =>
      SessionState(index: _index, playing: _playing, loops: _loops);

  /// Resumes at the saved sentence and starts looping it.
  Future<void> start() async {
    final saved = await store.loadIndex(pack.id);
    _index = (saved ?? 0).clamp(0, pack.sentences.length - 1);
    await store.saveLastPackId(pack.id);
    final resumed = saved != null && saved > 0;
    _log('start pack=${pack.id} index=$_index resumed=$resumed');
    _begin(
      '${resumed ? 'Resuming' : 'Starting'}. '
      'Sentence ${_index + 1} of ${pack.sentences.length}.',
    );
  }

  Future<void> repeat() async {
    _log('repeat index=$_index');
    await _halt();
    _loops = 0;
    _begin(null);
  }

  Future<void> next() async {
    await _halt();
    if (_index == pack.sentences.length - 1) {
      _log('next blocked at last index=$_index');
      _begin('Last sentence.');
      return;
    }
    _practised.add(_index);
    await _move(_index + 1, 'next');
  }

  /// Gives up on the current sentence and moves on. It moves like [next] but
  /// does not count the sentence as practised, and says so.
  Future<void> skip() async {
    await _halt();
    if (_index == pack.sentences.length - 1) {
      _log('skip blocked at last index=$_index');
      _begin('Last sentence.');
      return;
    }
    await _move(_index + 1, 'skip', cue: 'Skipped. Sentence ${_index + 2}.');
  }

  /// Says where the learner is, then carries on with the same sentence.
  Future<void> whereAmI() async {
    _log('where index=$_index');
    await _halt();
    _begin(
      'Sentence ${_index + 1} of ${pack.sentences.length}, '
      '${pack.title}.',
    );
  }

  /// Reports practice so far. The engine has no scoring yet, so this counts
  /// what the learner did, not how well.
  Future<void> howAmIDoing() async {
    _log('progress index=$_index');
    await _halt();
    _begin(
      '${_practised.length} of ${pack.sentences.length} sentences practised. '
      '$_loops ${_loops == 1 ? 'play' : 'plays'} of this sentence, '
      '$_totalLoops in this session.',
    );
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
    await speaker.stop();
    _begin(null);
  }

  Future<void> stop() async {
    _log('stop index=$_index');
    await _halt();
    await _states.close();
  }

  Future<void> _move(int to, String why, {String? cue}) async {
    _index = to;
    _loops = 0;
    await store.saveIndex(pack.id, _index);
    _log('$why index=$_index');
    _begin(cue ?? 'Sentence ${_index + 1}.');
  }

  Future<void> _halt() async {
    _generation++;
    _playing = false;
    await player.stop();
    await speaker.stop();
  }

  void _begin(String? cue) {
    _stopAsked = false;
    final generation = ++_generation;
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
      _totalLoops++;
      _log('loop index=$_index loops=$_loops ms=${sentence.durationMs}');
      _emit();
      await Future<void>.delayed(
        Duration(milliseconds: sentence.durationMs) + shadowGap,
      );
    }
  }

  void _emit() {
    if (!_states.isClosed) _states.add(state);
  }

  void _log(String message) => log?.call(message);
}
