// Intent (the owner's words): "Coach commands said by a person are heard in
// time far more often", and ordinary speech must not become a command. Every
// text below is what the second recogniser really wrote for a recording, noted
// beside what that recording said, so a change to the matching that loses an
// accented command or obeys a sentence shows here.
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/voice/sound_match.dart';
import 'package:screenless_shadowing/voice/voice_command.dart';

void main() {
  const readings = {
    VoiceCommand.next: ['Catch maxed', 'Catch next', 'Coach net'],
    VoiceCommand.skip: ['Cautious skip', "Coch's peep", 'Court skip'],
    VoiceCommand.pause: ["Coach Paul's", 'Couch pulse', 'Cut paws', 'Coach pos'],
    VoiceCommand.resume: ['Coach Vizum', 'Courtism', 'Coach brisson'],
    VoiceCommand.back: ['Goats back', 'Quicks back', 'Codes back'],
    VoiceCommand.repeat: ['Cult repeat', 'Clutch repeat'],
    VoiceCommand.stop: ['Gosh, stop.', 'Coach Stout'],
    VoiceCommand.whereAmI: ['Quote where am i?', 'Coach where on i'],
    VoiceCommand.howAmIDoing: ["God's how I'm a-doing", 'Coz how am i doing?'],
  };
  for (final MapEntry(key: command, value: texts) in readings.entries) {
    test('accented readings of "Coach ${command.words}" are that command', () {
      for (final text in texts) {
        expect(matchWithWakeWord(text)?.command, command, reason: text);
      }
    });
  }

  test('speech without the wake word is not for the app', () {
    for (final text in [
      'How are you today?',
      'How am I doing?',
      'But',
      '',
    ]) {
      expect(matchWithWakeWord(text), isNull, reason: text);
    }
  });

  test('the wake word alone is noticed, without a command', () {
    for (final text in ['Couch', 'Cut']) {
      final match = matchWithWakeWord(text);
      expect(match, isNotNull, reason: text);
      expect(match!.command, isNull, reason: text);
    }
  });

  test('a command without the wake word is matched when asked for', () {
    // What was written for "stop", said a second after "Coach".
    expect(matchBareCommand('Stup'), VoiceCommand.stop);
    expect(matchBareCommand('Good morning'), isNull);
  });

  test("the sentence being practised is the learner's try", () {
    const sentence = 'Good morning. How are you today?';
    expect(soundsLikeSentence('Good morning', sentence, bare: true), isTrue);
    expect(soundsLikeSentence('How are you today', sentence), isTrue);
    expect(soundsLikeSentence('Catch next', sentence), isFalse);
    expect(soundsLikeSentence('Stup', sentence, bare: true), isFalse);
  });
}
