// Intent: SCS-8 scoring switch and OpenRouter key on the phone, labelled for
// TalkBack (AGENTS.md), plus the stored mastery that the gate reads back after
// the app restarts.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/audio/adapters.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/scoring/scoring_settings.dart';
import 'package:screenless_shadowing/ui/scoring_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('saves the key and switch, and refuses scoring without a key',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final saved = <(String, bool)>[];
    await tester.pumpWidget(MaterialApp(
      home: ScoringScreen(
        initialKey: '',
        initialEnabled: true,
        save: (key, enabled) async => saved.add((key, enabled)),
      ),
    ));

    expect(find.bySemanticsLabel('Score my attempts'), findsWidgets);
    expect(find.bySemanticsLabel('OpenRouter key'), findsOneWidget);

    await tester.tap(find.text('Save scoring settings'));
    await tester.pump();
    expect(saved, isEmpty);
    expect(
      find.text('Scoring needs an OpenRouter key. Enter one or turn scoring off.'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), '  sk-or-v1-abc  ');
    await tester.tap(find.text('Save scoring settings'));
    await tester.pump();
    expect(saved, [('  sk-or-v1-abc  ', true)]);
    expect(find.text('Saved. Scoring is on for the next session.'), findsOneWidget);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.obscureText, isTrue);
    semantics.dispose();
  });

  test('scoring is active only with a saved key and the switch on', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = ScoringSettings(prefs);
    expect(settings.active, isFalse);

    await settings.save(key: ' sk-or-v1-abc ', enabled: true);
    expect(settings.key, 'sk-or-v1-abc');
    expect(settings.active, isTrue);

    await settings.save(key: 'sk-or-v1-abc', enabled: false);
    expect(settings.active, isFalse);
  });

  test('mastery survives a restart and a pass overrides an earlier skip',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = PrefsMasteryStore(prefs);

    await store.save('gettysburg', '001', Mastery.skipped);
    await store.save('gettysburg', '002', Mastery.mastered);
    expect(await PrefsMasteryStore(prefs).load('gettysburg'),
        {'001': Mastery.skipped, '002': Mastery.mastered});

    await store.save('gettysburg', '001', Mastery.mastered);
    await store.save('gettysburg', '002', Mastery.skipped);
    expect(await PrefsMasteryStore(prefs).load('gettysburg'),
        {'001': Mastery.mastered, '002': Mastery.mastered});
    expect(await PrefsMasteryStore(prefs).load('other'), isEmpty);
  });
}
