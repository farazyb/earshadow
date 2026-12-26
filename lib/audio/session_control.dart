import 'package:flutter/foundation.dart';

import '../engine/session_engine.dart';
import '../pack/pack.dart';

/// Where the app's one practice session stands.
sealed class SessionStatus {
  const SessionStatus();
}

class NoSession extends SessionStatus {
  const NoSession();
}

class SessionRunning extends SessionStatus {
  const SessionRunning(this.pack, {this.state, this.voiceProblem});

  final Pack pack;

  /// Null until the engine has started.
  final SessionState? state;

  /// Why voice commands are off, when they are.
  final String? voiceProblem;
}

/// The session is over and its result has not been closed yet.
class SessionEnded extends SessionStatus {
  const SessionEnded(this.pack, this.summary, this.practised);

  final Pack pack;
  final SessionSummary summary;

  /// Time spent playing, pauses left out.
  final Duration practised;
}

/// What the screens may do with the session.
abstract class SessionControl {
  ValueListenable<SessionStatus> get status;

  /// Throws when the session cannot start, leaving [status] at [NoSession].
  Future<void> start(Pack pack);

  Future<void> stop();
  Future<void> resume();
  Future<void> pause();
  Future<void> repeat();
  Future<void> next();
  Future<void> back();

  /// Closes the result of a session that ended.
  void dismiss();
}

String minutesPractised(Duration practised) {
  if (practised.inSeconds < 60) return 'under a minute';
  final minutes = (practised.inSeconds / 60).round();
  return '$minutes ${minutes == 1 ? 'minute' : 'minutes'}';
}

/// The result as said aloud, for a learner whose screen is off.
String spokenResult(SessionSummary summary, Duration practised) {
  final count = summary.scored ? summary.passed : summary.practised;
  final sentences = count == 1 ? 'sentence' : 'sentences';
  final word = summary.hardestWord;
  return 'Session done. $count $sentences '
      '${summary.scored ? 'passed' : 'practised'} in '
      '${minutesPractised(practised)}.'
      '${word == null ? '' : ' Hardest word: $word.'}';
}
