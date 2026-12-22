// Intent (the captain's words): "a home-screen shortcut that starts or
// resumes a session", and voice control that is off must be said, not silent.
// A shortcut used before the packs have loaded still starts a session once
// they have; used while a session runs it resumes that session instead of
// starting another.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/ui/setup_screen.dart';

import 'support/fakes.dart';

class _Screen {
  _Screen({this.resumes, this.voiceProblem});

  final Future<bool> Function()? resumes;
  final String? voiceProblem;
  final started = <Pack>[];
  late void Function() shortcut;

  Widget build() => MaterialApp(
        home: SetupScreen(
          loadPacks: () async => [threeSentencePack()],
          start: (p) async {
            started.add(p);
            return voiceProblem;
          },
          stop: () async {},
          lastPackId: () async => null,
          resume: resumes,
          listenForShortcut: (onStart) => shortcut = onStart,
        ),
      );
}

void main() {
  testWidgets('a shortcut that arrives before the packs load starts a session',
      (tester) async {
    final s = _Screen();
    await tester.pumpWidget(s.build());
    s.shortcut();
    await tester.pumpAndSettle();

    expect(s.started.map((p) => p.id), ['three']);
  });

  testWidgets('a shortcut while a session runs resumes it, not restarts it',
      (tester) async {
    var resumed = 0;
    final s = _Screen(resumes: () async {
      resumed++;
      return true;
    });
    await tester.pumpWidget(s.build());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();

    s.shortcut();
    await tester.pumpAndSettle();

    expect(s.started.length, 1);
    expect(resumed, 1);
  });

  testWidgets('a session that voice stopped starts afresh from the shortcut',
      (tester) async {
    final s = _Screen(resumes: () async => false);
    await tester.pumpWidget(s.build());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();

    s.shortcut();
    await tester.pumpAndSettle();

    expect(s.started.length, 2);
  });

  testWidgets('says when voice commands are off and that earbuds still work',
      (tester) async {
    final s = _Screen(voiceProblem: 'Microphone permission was refused');
    await tester.pumpWidget(s.build());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Voice commands are off'), findsOneWidget);
    expect(find.textContaining('Microphone permission was refused'),
        findsOneWidget);
    expect(find.textContaining('earbud button still works'), findsOneWidget);
  });
}
