// Intent: "one setup screen that works with TalkBack to pick material and
// start a session".
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/ui/setup_screen.dart';
import 'package:screenless_shadowing/voice/session_start.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('names the pack choice and start button, and starts the pack', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final started = <Pack>[];
    final pack = threeSentencePack();

    await tester.pumpWidget(
      MaterialApp(
        home: SetupScreen(
          loadPacks: () async => [pack],
          start: (p) async {
            started.add(p);
            return const SessionStart();
          },
          stop: () async {},
          lastPackId: () async => null,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel(RegExp('Practice material')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Three')), findsOneWidget);
    expect(find.bySemanticsLabel('Start session'), findsOneWidget);

    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();

    expect(started.single.id, 'three');
    expect(find.textContaining('Session running'), findsOneWidget);
    expect(find.bySemanticsLabel('Stop session'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('shows why a session could not start', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SetupScreen(
          loadPacks: () async => [threeSentencePack()],
          start: (p) async => throw StateError('no audio output'),
          stop: () async {},
          lastPackId: () async => null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();

    expect(find.textContaining('no audio output'), findsOneWidget);
    expect(find.text('Start session'), findsOneWidget);
  });
}
