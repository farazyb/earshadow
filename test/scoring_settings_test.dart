// Intent: the practice mode, OpenRouter key, pass mark and microphone choice
// in Settings, labelled for TalkBack (AGENTS.md), with the key kept apart from
// the other settings; plus the stored mastery that the gate reads back after the
// app restarts.
import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/audio/adapters.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/scoring/scoring_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/shell.dart';

/// Opens Settings on the whole app, with [keys] as the phone's key store.
Future<Shell> _settings(WidgetTester tester, KeyStore keys) async {
  final s = Shell(keys: keys);
  await s.pump(tester);
  await tester.tap(find.text('Settings'));
  await tester.pumpAndSettle();
  return s;
}

Future<void> _enter(WidgetTester tester, String row, String value) async {
  await tester.tap(find.text(row));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), value);
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('saves the settings and refuses a bad pass mark', (tester) async {
    final semantics = tester.ensureSemantics();
    final keys = MemoryKeys();
    final s = await _settings(tester, keys);

    // A tappable node carries the label: the text beside a bare switch would
    // leave TalkBack reading an unnamed toggle.
    expect(
      find.semantics.byPredicate((node) =>
          node.label.startsWith('Record with the phone microphone') &&
          node.getSemanticsData().hasAction(SemanticsAction.tap)),
      findsOneWidget,
    );
    expect(find.text('Not set'), findsWidgets);

    await _enter(tester, 'Pass mark', '120');
    expect(find.textContaining('The pass mark must be a number'), findsOneWidget);
    expect(s.prefs.getInt('scoring.passScore'), isNull);
    await tester.enterText(find.byType(TextField), '80');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('80 of 100'), findsOneWidget);

    await tester.tap(find.text('OpenRouter key'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('OpenRouter key'), findsWidgets);
    expect(tester.widget<TextField>(find.byType(TextField)).obscureText, isTrue);
    await tester.enterText(find.byType(TextField), 'sk-or-v1-abc');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(keys.value, 'sk-or-v1-abc');
    expect(find.text('Saved'), findsOneWidget);

    await tester.tap(find.text('Just repeat'));
    await tester.scrollUntilVisible(
      find.text('Record with the phone microphone'),
      200,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record with the phone microphone'));
    await tester.pumpAndSettle();

    final saved = await ScoringSettings.load(s.prefs, keys);
    expect(saved.passScore, 80);
    expect(saved.phoneMic, isTrue);
    expect(saved.active, isFalse);
    semantics.dispose();
  });

  testWidgets('Scored without a key says it only repeats until one is entered', (
    tester,
  ) async {
    final s = Shell();
    await s.pump(tester);

    expect(
      find.text('Needs an OpenRouter key. Until then the sentence just repeats.'),
      findsOneWidget,
    );
  });

  // Bug: a refused write to secure storage left Save doing nothing at all.
  testWidgets('a key the phone cannot store is reported on the screen',
      (tester) async {
    await _settings(tester, BrokenKeys());

    await _enter(tester, 'OpenRouter key', 'sk-or-v1-abc');

    expect(
      find.text('Could not save. This phone could not store the key.'),
      findsOneWidget,
    );
  });

  test('scoring is active only with a saved key and Scored chosen', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final keys = MemoryKeys();
    var settings = await ScoringSettings.load(prefs, keys);
    expect(settings.active, isFalse);
    expect(settings.passScore, 70);
    expect(settings.phoneMic, isFalse);

    await settings.setKey(' sk-or-v1-abc ');
    await settings.setMode(PracticeMode.scored);
    await settings.setPassScore(80);
    await settings.setPhoneMic(true);
    settings = await ScoringSettings.load(prefs, keys);
    expect(settings.key, 'sk-or-v1-abc');
    expect(settings.active, isTrue);
    expect(settings.passScore, 80);
    expect(settings.phoneMic, isTrue);

    await settings.setMode(PracticeMode.justRepeat);
    expect(settings.active, isFalse);
  });

  test('a key store that cannot be read leaves scoring off, not the app broken',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final settings = await ScoringSettings.load(prefs, BrokenKeys());

    expect(settings.hasKey, isFalse);
    expect(settings.active, isFalse);
    expect(settings.passScore, 70);
  });

  test('the key is kept in the key store, never in the preferences', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final keys = MemoryKeys();
    final settings = await ScoringSettings.load(prefs, keys);

    await settings.setKey('sk-or-v1-abc');

    expect(keys.value, 'sk-or-v1-abc');
    for (final k in prefs.getKeys()) {
      expect(prefs.get(k).toString(), isNot(contains('sk-or-v1-abc')));
    }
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

  // Intent: the choice that a debug build, and only a debug build, takes the
  // key over USB: a key left in the app's folder moves into the
  // key store and the file is deleted.
  test('a key left for a debug build moves into the key store and the file goes',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final keys = MemoryKeys();
    final dir = Directory.systemTemp.createTempSync('keyimport');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/openrouter.key')
      ..writeAsStringSync('sk-or-v1-pushed');

    final settings = await ScoringSettings.load(prefs, keys, importFile: file);

    expect(settings.key, 'sk-or-v1-pushed');
    expect(keys.value, 'sk-or-v1-pushed');
    expect(file.existsSync(), isFalse);
  });

  test('a key that cannot be stored stays in the file for another try',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final dir = Directory.systemTemp.createTempSync('keyimport');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/openrouter.key')
      ..writeAsStringSync('sk-or-v1-pushed');

    final settings =
        await ScoringSettings.load(prefs, BrokenKeys(), importFile: file);

    expect(settings.hasKey, isFalse);
    expect(file.existsSync(), isTrue);
  });

  // Intent: a bad import file must not stop plain practice or the
  // settings screen, so the saved key still loads.
  test('an import file that cannot be read leaves the saved key in use',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final keys = MemoryKeys()..value = 'sk-or-v1-saved';
    final dir = Directory.systemTemp.createTempSync('keyimport');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/openrouter.key')
      ..writeAsBytesSync([0xff, 0xfe, 0xfd]);

    final settings = await ScoringSettings.load(prefs, keys, importFile: file);

    expect(settings.key, 'sk-or-v1-saved');
    expect(keys.value, 'sk-or-v1-saved');
  });
}
