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

  /// The pack being run in order; null in a timed session across packs.
  final Pack? pack;

  /// Null until the engine has started.
  final SessionState? state;

  /// Why voice commands are off, when they are.
  final String? voiceProblem;
}

/// The session is over and its result has not been closed yet.
class SessionEnded extends SessionStatus {
  const SessionEnded(this.pack, this.summary, this.practised);

  /// Null after a timed session.
  final Pack? pack;
  final SessionSummary summary;

  /// Time spent playing, pauses left out.
  final Duration practised;
}

/// What the screens may do with the session.
abstract class SessionControl {
  ValueListenable<SessionStatus> get status;

  /// Brings the background service up ahead of a start, while the app is still
  /// on screen: Android refuses a microphone service once the screen is off,
  /// and the learner may lock the phone during Get ready.
  Future<void> holdService();

  /// Ends what [holdService] started, when no session follows.
  Future<void> releaseService();

  /// Practises [pack] in order. Throws when the session cannot start, leaving
  /// [status] at [NoSession].
  Future<void> start(Pack pack);

  /// Practises what is ready across [packs] for [length]. Throws as [start]
  /// does.
  Future<void> startToday(List<Pack> packs, Duration length);

  /// Practises [items] in that order for [length]. Throws as [start] does.
  Future<void> startSentences(List<PracticeItem> items, Duration length);

  Future<void> stop();
  Future<void> resume();
  Future<void> pause();
  Future<void> repeat();
  Future<void> next();
  Future<void> back();

  /// Closes the result of a session that ended.
  void dismiss();
}

/// Said when a timed session has nothing to run.
const nothingDue = 'Nothing is due today.';

String minutesPractised(Duration practised) {
  if (practised.inSeconds < 60) return 'under a minute';
  final minutes = (practised.inSeconds / 60).round();
  return '$minutes ${minutes == 1 ? 'minute' : 'minutes'}';
}

/// The result as said aloud, for a learner whose screen is off.
String spokenResult(SessionSummary summary, Duration practised) {
  final sentences = summary.passed == 1 ? 'sentence' : 'sentences';
  final tomorrow = summary.backTomorrow;
  final word = summary.hardestWord;
  return 'Session done. ${summary.passed} $sentences passed in '
      '${minutesPractised(practised)}.'
      '${tomorrow == 0 ? '' : ' $tomorrow back tomorrow.'}'
      '${word == null ? '' : ' Hardest word: $word.'}';
}
