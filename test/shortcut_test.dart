// Intent (the captain's words): "a home-screen shortcut that starts or
// resumes a session", and voice control that is off must be said, not silent.
// A shortcut used before the packs have loaded still starts a session once
// they have; used while a session runs it resumes that session instead of
// starting another. As any Start, it goes through Get ready.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'support/shell.dart';

void main() {
  testWidgets(
    'a shortcut that arrives before the packs load starts a session',
    (tester) async {
      final loaded = Completer<void>();
      final s = Shell(packsLoaded: loaded);
      await s.pump(tester, settle: false);
      s.shortcut!();
      await tester.pump();
      expect(s.session.startedToday, isEmpty);

      loaded.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text('Get ready'), findsOneWidget);
      await countDown(tester);

      expect(s.session.startedToday, [const Duration(minutes: 10)]);
    },
  );

  testWidgets('a shortcut repeated while the session is still starting starts '
      'it once', (tester) async {
    final gate = Completer<void>();
    final s = Shell()..session.startGate = gate;
    await s.pump(tester);

    s.shortcut!();
    await tester.pump();
    s.shortcut!();
    await countDown(tester);
    s.shortcut!();
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();

    expect(s.session.startedToday.length, 1);
  });

  testWidgets('a shortcut while a session runs resumes it, not restarts it', (
    tester,
  ) async {
    final s = Shell();
    await s.pump(tester);
    s.shortcut!();
    await countDown(tester);

    s.shortcut!();
    await tester.pumpAndSettle();

    expect(s.session.startedToday.length, 1);
    expect(s.session.calls, ['resume']);
  });

  testWidgets('a session that voice stopped starts afresh from the shortcut', (
    tester,
  ) async {
    final s = Shell();
    await s.pump(tester);
    s.shortcut!();
    await countDown(tester);
    s.session.end();
    await tester.pumpAndSettle();

    s.shortcut!();
    await countDown(tester);

    expect(s.session.startedToday.length, 2);
  });

  // Every sentence passed today is due tomorrow at the earliest, and the
  // shortcut is used without looking.
  testWidgets('a shortcut with nothing due says so and starts nothing', (
    tester,
  ) async {
    final s = Shell(stored: {'review.three': passedNotDue(3)});
    await s.pump(tester);

    s.shortcut!();
    await countDown(tester);

    expect(s.speaker.spoken, ['Nothing is due today.']);
    expect(s.session.startedToday, isEmpty);
    expect(find.text('Get ready'), findsNothing);
  });

  testWidgets('shows why voice commands are off', (tester) async {
    final s = Shell()
      ..session.voiceProblem =
          'Voice commands are off: Microphone permission was '
          'refused. The earbud button still works.';
    await s.pump(tester);
    s.shortcut!();
    await countDown(tester);

    expect(find.textContaining('Voice commands are off'), findsOneWidget);
    expect(
      find.textContaining('Microphone permission was refused'),
      findsOneWidget,
    );
    expect(find.textContaining('earbud button still works'), findsOneWidget);
  });
}
