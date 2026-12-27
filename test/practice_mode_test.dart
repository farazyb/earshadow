// Intent (the task "Play your own try back to you"): "A third practice mode,
// Hear yourself, needs no key". It is chosen where the other two are, and a
// learner who had turned scoring off before keeps Just repeat.
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/scoring/scoring_settings.dart';

import 'support/shell.dart';

Future<PracticeMode> _saved(Shell s) async =>
    (await ScoringSettings.load(s.prefs, s.keys!)).mode;

void main() {
  testWidgets('Welcome offers Hear yourself and asks no key for it', (
    tester,
  ) async {
    final s = Shell(welcomeDone: false);
    await s.pump(tester);

    await tester.scrollUntilVisible(find.text('Hear yourself'), 200);
    await tester.tap(find.text('Hear yourself'));
    await tester.pumpAndSettle();

    expect(await _saved(s), PracticeMode.hearYourself);
    expect(find.textContaining('Add the key later'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Your try is played back to you. No key, no marks.'),
      200,
    );
  });

  testWidgets('chosen in Settings, Hear yourself hides the key and pass mark '
      'and Today names it', (tester) async {
    final s = Shell();
    await s.pump(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hear yourself'));
    await tester.pumpAndSettle();

    expect(find.text('OpenRouter key'), findsNothing);
    expect(find.text('Pass mark'), findsNothing);
    expect(await _saved(s), PracticeMode.hearYourself);

    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.text('Hear yourself'), findsOneWidget);
    expect(
      find.text('Your try is played back to you. Next counts it as passed.'),
      findsOneWidget,
    );
  });

  testWidgets('scoring turned off before there were three modes reads as Just '
      'repeat', (tester) async {
    final s = Shell(stored: {'scoring.enabled': false});
    await s.pump(tester);

    expect(find.text('Just repeat'), findsOneWidget);
    expect(await _saved(s), PracticeMode.justRepeat);
  });
}
