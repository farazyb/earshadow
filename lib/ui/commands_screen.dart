import 'package:material_ui/material_ui.dart';

import '../voice/voice_command.dart';
import 'common.dart';

/// The voice commands and the earbud presses.
class CommandsScreen extends StatelessWidget {
  const CommandsScreen({super.key});

  static String _does(VoiceCommand command) => switch (command) {
        VoiceCommand.repeat => 'Play the sentence again',
        VoiceCommand.next => 'Go on one sentence',
        VoiceCommand.back => 'Go back one sentence',
        VoiceCommand.skip => 'Leave this sentence for later',
        VoiceCommand.pause => 'Hold the session',
        VoiceCommand.resume => 'Go on after a pause',
        VoiceCommand.stop => 'Say it twice to end',
        VoiceCommand.whereAmI => 'Hear which sentence this is',
        VoiceCommand.howAmIDoing => 'Hear how far you are',
      };

  static String _capital(String s) => s[0].toUpperCase() + s.substring(1);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('What you can say')),
      body: SafeArea(
        child: ListView(
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text('Say $wakeWord, then one of these.'),
            ),
            for (final command in VoiceCommand.values)
              ListTile(
                title: Text(_capital(command.words)),
                subtitle: Text(_does(command)),
              ),
            const SectionHeading('Earbud button'),
            const ListTile(
              title: Text('One press'),
              subtitle: Text('Play the sentence again'),
            ),
            const ListTile(
              title: Text('Two presses'),
              subtitle: Text('Go on one sentence'),
            ),
            const ListTile(
              title: Text('Three presses'),
              subtitle: Text('Go back one sentence'),
            ),
          ],
        ),
      ),
    );
  }
}
