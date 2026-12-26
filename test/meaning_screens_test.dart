// Intent (the task "Give new sentences a meaning and a slow play first", with
// the screens of "Plan the features and screens of earshadow's final
// version"): Welcome and Settings choose the language or no meanings, Settings
// can turn slow first off, and the Session screen shows the meaning and says
// when the play is slow or the turn a warm-up.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/pack/pack.dart';

import 'support/fakes.dart';
import 'support/shell.dart';

Future<void> _choose(WidgetTester tester, String language) async {
  await tester.tap(find.text('Say the meaning in'));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.text(language),
    200,
    scrollable: find.descendant(
      of: find.byType(SimpleDialog),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.tap(find.text(language));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Settings starts with no meanings and downloads the chosen '
      'language', (tester) async {
    final s = Shell();
    s.translator.downloadGate = Completer<void>();
    await s.pump(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No meanings.'), findsOneWidget);
    expect(s.translator.downloads, isEmpty);

    await _choose(tester, 'Spanish');

    expect(s.prefs.getString('meaning.language'), 'es');
    expect(s.translator.downloads, ['es']);
    expect(find.textContaining('It waits for Wi-Fi.'), findsOneWidget);
    s.translator.downloadGate!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Ready to use'), findsOneWidget);

    await _choose(tester, 'No meanings');
    expect(s.prefs.getString('meaning.language'), isNull);
  });

  testWidgets('a language the phone cannot speak says its meanings are only '
      'shown', (tester) async {
    final s = Shell();
    await s.pump(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    await _choose(tester, 'Persian');

    expect(find.textContaining('only on the screen'), findsOneWidget);
  });

  testWidgets('slow first starts on and can be turned off', (tester) async {
    final s = Shell();
    await s.pump(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Play slowly first'),
          )
          .value,
      isTrue,
    );

    await tester.tap(find.text('Play slowly first'));
    await tester.pumpAndSettle();

    expect(s.prefs.getBool('meaning.slowFirst'), isFalse);
  });

  testWidgets('Welcome offers the language before how to practise', (
    tester,
  ) async {
    final s = Shell(welcomeDone: false);
    await s.pump(tester);
    expect(
      tester.getTopLeft(find.text('2. Meaning in your language')).dy,
      lessThan(tester.getTopLeft(find.text('3. How you practise')).dy),
    );

    await _choose(tester, 'Spanish');

    expect(s.prefs.getString('meaning.language'), 'es');
    expect(s.translator.downloads, ['es']);
  });

  testWidgets('the Session screen shows the meaning, the slow play and the '
      'warm-up turn', (tester) async {
    final s = Shell(stored: {'meaning.language': 'fa'});
    await s.pump(tester);
    await tester.tap(find.text('Start practice'));
    await tester.pump();
    await tester.tap(find.text('Start now'));
    await tester.pumpAndSettle();
    final pack = threeSentencePack();
    SessionState state(
      SessionPhase phase, {
      bool slow = false,
      bool warmUp = false,
    }) => SessionState(
      index: 0,
      playing: true,
      loops: 0,
      item: PracticeItem(pack, pack.sentences.first),
      phase: phase,
      meaning: 'جمله شماره ۱.',
      slow: slow,
      warmUp: warmUp,
    );

    s.session.report(state(SessionPhase.listen, slow: true));
    await tester.pump();
    expect(find.text('Slowly'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('جمله شماره ۱.')).textDirection,
      TextDirection.rtl,
    );

    s.session.report(state(SessionPhase.yourTurn, warmUp: true));
    await tester.pump();
    expect(find.text('Warm-up, no score'), findsOneWidget);
    expect(find.text('Say the sentence'), findsNothing);
  });
}
