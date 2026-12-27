// Intent (the captain's words for the first screen): "one setup screen that
// works with TalkBack to pick material and start a session", now spread over
// the screens of the approved final-version plan: the app opens on Today with a
// labelled bottom bar, Start always shows Get ready with a spoken 3, 2, 1 and
// Cancel, a stopped session shows its result, and the first launch asks for the
// microphone without needing a key. Today runs a 5, 10 (default) or 20 minute
// session across packs, and the result gives the passes, what is back
// tomorrow and the hardest word.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/audio/session_control.dart';

import 'support/shell.dart';

void main() {
  testWidgets('opens on Today with a labelled bar of four destinations', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final s = Shell();
    await s.pump(tester);

    for (final label in ['Today', 'Packs', 'Progress', 'Settings']) {
      expect(find.bySemanticsLabel(RegExp('^$label\n')), findsOneWidget);
    }
    expect(find.bySemanticsLabel('Start practice'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        RegExp(r'^3\nsentences ready\n0 back again, 3 new$'),
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('Start counts 3, 2, 1 aloud on Get ready, then runs 10 minutes', (
    tester,
  ) async {
    final s = Shell();
    await s.pump(tester);

    await tester.tap(find.text('Start practice'));
    await tester.pump();
    await tester.pump();

    expect(find.text('Get ready'), findsOneWidget);
    expect(find.text('Earbuds connected'), findsOneWidget);
    expect(s.session.startedToday, isEmpty);

    await countDown(tester);

    expect(s.speaker.spoken, ['Earbuds connected.', '3', '2', '1']);
    expect(s.session.startedToday, [const Duration(minutes: 10)]);
  });

  testWidgets('the chosen length is used and kept', (tester) async {
    final s = Shell();
    await s.pump(tester);

    await tester.tap(find.text('5 min'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start practice'));
    await tester.pump();
    await tester.tap(find.text('Start now'));
    await tester.pumpAndSettle();

    expect(s.session.startedToday, [const Duration(minutes: 5)]);
    expect(s.prefs.getInt('today.minutes'), 5);
  });

  testWidgets('a pack shows when each sentence comes back', (tester) async {
    final s = Shell(stored: {'review.three': passedNotDue(1)});
    await s.pump(tester);
    await tester.tap(find.text('Packs'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Three'));
    await tester.pumpAndSettle();

    expect(find.text('Passed, back in 7 days'), findsOneWidget);
    expect(find.text('New'), findsNWidgets(2));
  });

  // Intent (the fault found on the draft, see get_ready_service_test.dart):
  // the background service is up while Get ready shows, and Cancel ends it.
  testWidgets('Cancel on Get ready starts nothing', (tester) async {
    final s = Shell();
    await s.pump(tester);
    await tester.tap(find.text('Start practice'));
    await tester.pump();
    expect(s.session.service, ['hold']);

    await tester.tap(find.text('Cancel'));
    await countDown(tester);

    expect(s.session.service, ['hold', 'release']);
    expect(s.session.startedToday, isEmpty);
    expect(find.text('Start practice'), findsOneWidget);
  });

  testWidgets('a pack is picked in Packs, heard and practised in order', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final s = Shell();
    await s.pump(tester);
    await tester.tap(find.text('Packs'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('^Three')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sentence number 2.'));
    expect(s.previews, ['s2']);

    await tester.tap(find.text('Practise this pack'));
    await tester.pump();
    await tester.tap(find.text('Start now'));
    await tester.pumpAndSettle();

    expect(s.session.started.single.id, 'three');
    expect(find.text('Stop'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a stopped session shows its result until Done', (tester) async {
    final s = Shell();
    await s.pump(tester);
    await tester.tap(find.text('Start practice'));
    await tester.pump();
    await tester.tap(find.text('Start now'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();

    expect(find.text('Session done'), findsOneWidget);
    expect(find.text('sentences passed'), findsOneWidget);
    expect(find.text('in 5 minutes'), findsOneWidget);
    expect(find.text('Back tomorrow'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('station'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.text('Start practice'), findsOneWidget);
  });

  // "Without scoring, Next after a full play counts as a pass."
  testWidgets('a Just repeat result counts passes and what is back tomorrow', (
    tester,
  ) async {
    final s = Shell();
    await s.pump(tester);
    await tester.tap(find.text('Start practice'));
    await tester.pump();
    await tester.tap(find.text('Start now'));
    await tester.pumpAndSettle();

    s.session.end(scored: false);
    await tester.pumpAndSettle();

    expect(find.text('sentences passed'), findsOneWidget);
    expect(find.text('Back tomorrow'), findsOneWidget);
  });

  testWidgets('shows why a session could not start', (tester) async {
    final s = Shell()..session.startFails = StateError('no audio output');
    await s.pump(tester);

    await tester.tap(find.text('Start practice'));
    await tester.pump();
    await tester.tap(find.text('Start now'));
    await tester.pumpAndSettle();

    expect(find.textContaining('no audio output'), findsOneWidget);
    expect(find.text('Start practice'), findsOneWidget);
  });

  testWidgets('the first launch needs the microphone and no key', (
    tester,
  ) async {
    final s = Shell(welcomeDone: false, microphoneAllowed: false);
    await s.pump(tester);
    expect(find.text('Welcome to Earshadow'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);

    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome to Earshadow'), findsOneWidget);

    s.microphoneAllowed = true;
    await tester.tap(find.text('Allow the microphone'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();

    expect(find.text('Start practice'), findsOneWidget);
    expect(s.prefs.getBool('welcome.done'), isTrue);
  });

  testWidgets('someone who practised before the welcome existed skips it', (
    tester,
  ) async {
    final s = Shell(welcomeDone: false, stored: {'lastPackId': 'three'});
    await s.pump(tester);

    expect(find.text('Start practice'), findsOneWidget);
  });

  test('the result is said with minutes, passes, tomorrow and word', () {
    final s = Shell();
    s.session.status.value = SessionRunning(s.packs.first);
    s.session.end();
    final ended = s.session.status.value as SessionEnded;

    expect(
      spokenResult(ended.summary, ended.practised),
      'Session done. 2 sentences passed in 5 minutes. 4 back tomorrow. '
      'Hardest word: station.',
    );
  });
}
