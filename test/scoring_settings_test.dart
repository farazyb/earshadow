// Intent: the scoring switch, OpenRouter key, pass mark and microphone choice
// on the phone, labelled for TalkBack (AGENTS.md), with the key kept apart from
// the other settings; plus the stored mastery that the gate reads back after the
// app restarts.
import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/audio/adapters.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/scoring/scoring_settings.dart';
import 'package:screenless_shadowing/ui/scoring_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryKeys implements KeyStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String key) async => value = key;
}

class _BrokenKeys implements KeyStore {
  @override
  Future<String?> read() => throw StateError('Keystore unavailable');

  @override
  Future<void> write(String key) => throw StateError('Keystore unavailable');
}

void main() {
  testWidgets('saves the settings, refuses a bad pass mark or a missing key',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final saved = <(String, bool, int, bool)>[];
    await tester.pumpWidget(MaterialApp(
      home: ScoringScreen(
        initialKey: '',
        initialEnabled: true,
        initialPassScore: 70,
        initialPhoneMic: false,
        save: (key, enabled, pass, mic) async =>
            saved.add((key, enabled, pass, mic)),
      ),
    ));

    // A tappable node carries the label: the text beside a bare switch would
    // leave TalkBack reading an unnamed toggle.
    expect(
      find.semantics.byPredicate((node) =>
          node.label == 'Score my attempts' &&
          node.getSemanticsData().hasAction(SemanticsAction.tap)),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('OpenRouter key'), findsOneWidget);
    expect(find.bySemanticsLabel('Pass mark out of 100'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Record with the phone microphone')),
        findsOneWidget);

    await tester.tap(find.text('Save scoring settings'));
    await tester.pump();
    expect(saved, isEmpty);
    expect(
      find.text('Scoring needs an OpenRouter key. Enter one or turn scoring off.'),
      findsOneWidget,
    );

    await tester.enterText(find.widgetWithText(TextField, 'Pass mark out of 100'), '120');
    await tester.enterText(find.widgetWithText(TextField, 'OpenRouter key'), 'sk-or-v1-abc');
    await tester.tap(find.text('Save scoring settings'));
    await tester.pump();
    expect(saved, isEmpty);
    expect(find.textContaining('The pass mark must be a number'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Pass mark out of 100'), '80');
    await tester.tap(find.text('Record with the phone microphone'));
    await tester.tap(find.text('Save scoring settings'));
    await tester.pump();
    expect(saved, [('sk-or-v1-abc', true, 80, true)]);
    expect(find.text('Saved. Scoring is on for the next session.'), findsOneWidget);

    final key = tester.widget<TextField>(find.widgetWithText(TextField, 'OpenRouter key'));
    expect(key.obscureText, isTrue);
    semantics.dispose();
  });

  // Bug: a refused write to secure storage left Save doing nothing at all.
  testWidgets('a key the phone cannot store is reported on the screen',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await ScoringSettings.load(
      await SharedPreferences.getInstance(),
      _BrokenKeys(),
    );
    await tester.pumpWidget(MaterialApp(
      home: ScoringScreen(
        initialKey: 'sk-or-v1-abc',
        initialEnabled: true,
        initialPassScore: 70,
        initialPhoneMic: false,
        save: (key, enabled, pass, mic) => settings.save(
          key: key,
          enabled: enabled,
          passScore: pass,
          phoneMic: mic,
        ),
      ),
    ));

    await tester.tap(find.text('Save scoring settings'));
    await tester.pump();

    expect(
      find.text('Could not save. This phone could not store the key.'),
      findsOneWidget,
    );
  });

  test('scoring is active only with a saved key and the switch on', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final keys = _MemoryKeys();
    var settings = await ScoringSettings.load(prefs, keys);
    expect(settings.active, isFalse);
    expect(settings.passScore, 70);
    expect(settings.phoneMic, isFalse);

    await settings.save(
        key: ' sk-or-v1-abc ', enabled: true, passScore: 80, phoneMic: true);
    settings = await ScoringSettings.load(prefs, keys);
    expect(settings.key, 'sk-or-v1-abc');
    expect(settings.active, isTrue);
    expect(settings.passScore, 80);
    expect(settings.phoneMic, isTrue);

    await settings.save(
        key: 'sk-or-v1-abc', enabled: false, passScore: 80, phoneMic: true);
    expect(settings.active, isFalse);
  });

  test('a key store that cannot be read leaves scoring off, not the app broken',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final settings = await ScoringSettings.load(prefs, _BrokenKeys());

    expect(settings.hasKey, isFalse);
    expect(settings.active, isFalse);
    expect(settings.passScore, 70);
  });

  test('the key is kept in the key store, never in the preferences', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final keys = _MemoryKeys();
    final settings = await ScoringSettings.load(prefs, keys);

    await settings.save(
        key: 'sk-or-v1-abc', enabled: true, passScore: 70, phoneMic: false);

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
    final keys = _MemoryKeys();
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
        await ScoringSettings.load(prefs, _BrokenKeys(), importFile: file);

    expect(settings.hasKey, isFalse);
    expect(file.existsSync(), isTrue);
  });

  // Intent: a bad import file must not stop plain practice or the
  // settings screen, so the saved key still loads.
  test('an import file that cannot be read leaves the saved key in use',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final keys = _MemoryKeys()..value = 'sk-or-v1-saved';
    final dir = Directory.systemTemp.createTempSync('keyimport');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/openrouter.key')
      ..writeAsBytesSync([0xff, 0xfe, 0xfd]);

    final settings = await ScoringSettings.load(prefs, keys, importFile: file);

    expect(settings.key, 'sk-or-v1-saved');
    expect(keys.value, 'sk-or-v1-saved');
  });
}
