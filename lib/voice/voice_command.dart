import '../engine/session_engine.dart';

/// What the learner can say after the wake word.
enum VoiceCommand {
  repeat('repeat'),
  next('next'),
  back('back'),
  skip('skip'),
  pause('pause'),
  resume('resume'),
  stop('stop'),
  whereAmI('where am I'),
  howAmIDoing('how am I doing');

  const VoiceCommand(this.words);

  /// The words spoken after the wake word.
  final String words;

  /// The name used in the keyword file for the phrase "[wakeWord] [words]".
  String get keywordName => 'coach_${words.toLowerCase().replaceAll(' ', '_')}';

  static VoiceCommand? fromKeywordName(String name) {
    for (final c in values) {
      if (c.keywordName == name) return c;
    }
    return null;
  }
}

const wakeWord = 'Coach';

/// Runs [command] on [engine]. [stop] ends the whole session, which takes
/// "stop" said twice.
Future<void> applyVoiceCommand(
  SessionEngine engine,
  VoiceCommand command, {
  required Future<void> Function() stop,
}) {
  switch (command) {
    case VoiceCommand.repeat:
      return engine.repeat(spoken: true);
    case VoiceCommand.next:
      return engine.next(spoken: true);
    case VoiceCommand.back:
      return engine.back(spoken: true);
    case VoiceCommand.skip:
      return engine.skip();
    case VoiceCommand.pause:
      return engine.pauseWithCue();
    case VoiceCommand.resume:
      return engine.resume(spoken: true);
    case VoiceCommand.stop:
      return _stopTwice(engine, stop);
    case VoiceCommand.whereAmI:
      return engine.whereAmI();
    case VoiceCommand.howAmIDoing:
      return engine.howAmIDoing();
  }
}

Future<void> _stopTwice(
  SessionEngine engine,
  Future<void> Function() stop,
) async {
  if (await engine.stopOrAsk()) await stop();
}
