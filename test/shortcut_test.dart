// Intent (the captain's words): "a home-screen shortcut that starts or
// resumes a session", and voice control that is off must be said, not silent.
// A shortcut used before the packs have loaded still starts a session once
// they have; used while a session runs it resumes that session instead of
// starting another.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/ui/setup_screen.dart';
import 'package:screenless_shadowing/voice/session_start.dart';

import 'support/fakes.dart';

class _Screen {
  _Screen({
    this.resumes,
    this.voiceProblem,
    this.screenOffSafe = true,
    this.packsLoaded,
    this.startGate,
  });

  final bool screenOffSafe;

  /// Holds start back until completed, as audio setup does.
  final Completer<void>? startGate;

  /// Holds loadPacks back until completed, as a cold start does.
  final Completer<void>? packsLoaded;

  final Future<bool> Function()? resumes;
  final String? voiceProblem;
  final started = <Pack>[];
  late void Function() shortcut;

  Widget build() => MaterialApp(
    home: SetupScreen(
      loadPacks: () async {
        await packsLoaded?.future;
        return [threeSentencePack()];
      },
      start: (p) async {
        started.add(p);
        await startGate?.future;
        return SessionStart(
          voiceProblem: voiceProblem,
          screenOffSafe: screenOffSafe,
        );
      },
      stop: () async {},
      lastPackId: () async => null,
      resume: resumes,
      listenForShortcut: (onStart) => shortcut = onStart,
    ),
  );
}

void main() {
  testWidgets(
    'a shortcut that arrives before the packs load starts a session',
    (tester) async {
      final loaded = Completer<void>();
      final s = _Screen(packsLoaded: loaded);
      await tester.pumpWidget(s.build());
      s.shortcut();
      await tester.pump();
      expect(s.started, isEmpty);

      loaded.complete();
      await tester.pumpAndSettle();

      expect(s.started.map((p) => p.id), ['three']);
    },
  );

  testWidgets('a shortcut repeated while the session is still starting starts '
      'it once', (tester) async {
    final gate = Completer<void>();
    final s = _Screen(startGate: gate);
    await tester.pumpWidget(s.build());
    await tester.pumpAndSettle();

    s.shortcut();
    await tester.pump();
    s.shortcut();
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();

    expect(s.started.length, 1);
  });

  testWidgets('a shortcut while a session runs resumes it, not restarts it', (
    tester,
  ) async {
    var resumed = 0;
    final s = _Screen(
      resumes: () async {
        resumed++;
        return true;
      },
    );
    await tester.pumpWidget(s.build());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();

    s.shortcut();
    await tester.pumpAndSettle();

    expect(s.started.length, 1);
    expect(resumed, 1);
  });

  testWidgets('a session that voice stopped starts afresh from the shortcut', (
    tester,
  ) async {
    final s = _Screen(resumes: () async => false);
    await tester.pumpWidget(s.build());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();

    s.shortcut();
    await tester.pumpAndSettle();

    expect(s.started.length, 2);
  });

  testWidgets('shows why voice commands are off', (tester) async {
    final s = _Screen(
      voiceProblem:
          'Voice commands are off: Microphone permission was '
          'refused. The earbud button still works.',
    );
    await tester.pumpWidget(s.build());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Voice commands are off'), findsOneWidget);
    expect(find.textContaining('You can turn the screen off'), findsOneWidget);
    expect(
      find.textContaining('Microphone permission was refused'),
      findsOneWidget,
    );
    expect(find.textContaining('earbud button still works'), findsOneWidget);
  });

  testWidgets('a session that cannot keep the microphone does not invite '
      'turning the screen off', (tester) async {
    final s = _Screen(
      voiceProblem:
          'Voice commands are off, and a session may stop when the '
          'screen turns off.',
      screenOffSafe: false,
    );
    await tester.pumpWidget(s.build());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Session running.'), findsOneWidget);
    expect(find.textContaining('You can turn the screen off'), findsNothing);
    expect(
      find.textContaining('may stop when the screen turns off'),
      findsOneWidget,
    );
  });
}
