/// What starting a session tells the setup screen.
class SessionStart {
  const SessionStart({this.voiceProblem, this.screenOffSafe = true});

  /// Why voice control is off, when it is.
  final String? voiceProblem;

  /// False when the session's foreground service cannot hold the microphone
  /// type, so Android may stop the session once the screen is off.
  final bool screenOffSafe;
}
