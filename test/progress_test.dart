// Intent (the task "Show practice time and the hardest words", from the
// approved final-version plan): Progress shows minutes practised for the last
// seven days, sentences passed in total and the five words most often named
// unclear, counted from the practice history; Practise these words starts a
// session of the sentences holding them; without scoring one sentence says the
// words need Scored practice; the chart has a spoken summary for TalkBack; an
// empty history shows one sentence and a Start button.
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/review/history.dart';
import 'package:screenless_shadowing/review/stats.dart';

import 'support/shell.dart';

/// The bundled sample, so words and sentences are ones a learner meets.
final _pack = Pack.fromJson(
  jsonDecode(File('assets/packs/gettysburg/manifest.json').readAsStringSync())
      as Map<String, dynamic>,
  const PackLocation.asset('assets/packs/gettysburg'),
);

TryRecord _try(
  DateTime time,
  String sentence, {
  String? unclear,
  double seconds = 12,
  String? pack,
}) => TryRecord(
  time: time,
  packId: pack ?? _pack.id,
  sentenceId: sentence,
  seconds: seconds,
  unclearWord: unclear,
);

Shell _shell({Map<String, Object> stored = const {}, List<Pack>? packs}) =>
    Shell(
      packs: packs ?? [_pack],
      stored: stored,
      keys: MemoryKeys()..value = 'a-key',
    );

Future<void> _openProgress(WidgetTester tester) async {
  await tester.tap(find.text('Progress'));
  await tester.pumpAndSettle();
}

Future<void> _startNow(WidgetTester tester) async {
  await tester.tap(find.text('Start now'));
  await tester.pumpAndSettle();
}

void main() {
  test('practice time is summed by day over today and the six before', () {
    final days = practisedByDay([
      _try(DateTime(2026, 12, 19, 23, 59), 's001', seconds: 60),
      _try(DateTime(2026, 12, 20, 0, 1), 's001', seconds: 60),
      _try(DateTime(2026, 12, 25, 23, 59), 's002', seconds: 12.5),
      _try(DateTime(2026, 12, 26, 0, 1), 's002', seconds: 30),
      _try(DateTime(2026, 12, 26, 13), 's003', seconds: 45.5),
    ], DateTime(2026, 12, 26, 14));

    expect(days, const [
      Duration(seconds: 60),
      Duration.zero,
      Duration.zero,
      Duration.zero,
      Duration.zero,
      Duration(milliseconds: 12500),
      Duration(milliseconds: 75500),
    ]);
  });

  test('the five words named most often, the latest of equals first', () {
    final at = DateTime(2026, 12, 26);
    final words = hardestWords([
      _try(at, 's001', unclear: 'conceived'),
      _try(at, 's002', unclear: 'conceived'),
      _try(at, 's001', unclear: 'conceived'),
      _try(at, 's004', unclear: 'dedicate'),
      _try(at, 's006', unclear: 'Dedicate'),
      _try(at, 's003', unclear: 'We'),
      _try(at, 's005', unclear: 'we'),
      _try(at, 's006', unclear: 'ground'),
      _try(at, 's006', unclear: 'hallow'),
      _try(at, 's002', unclear: 'Now'),
      _try(at, 's006', unclear: 'consecrate'),
      // None of these can be practised: the word is not in the sentence, the
      // pack is gone, or nothing was named.
      _try(at, 's001', unclear: 'station'),
      _try(at, 's001', unclear: 'station'),
      _try(at, 's001', unclear: 'station'),
      _try(at, 's001', unclear: 'station'),
      _try(at, 's001', unclear: 'nation', pack: 'removed'),
      _try(at, 's001'),
    ], [_pack]);

    expect([for (final w in words) '${w.word} ${w.misses}'], [
      'conceived 3',
      'we 2',
      'dedicate 2',
      'consecrate 1',
      'Now 1',
    ]);
  });

  test('sentences run where a word was missed first, then by harder word', () {
    final at = DateTime(2026, 12, 26);
    final history = [
      _try(at, 's002', unclear: 'conceived'),
      _try(at, 's002', unclear: 'conceived'),
      _try(at, 's008', unclear: 'here'),
    ];

    // A copy of a pack on the phone repeats its sentences.
    final items = sentencesHolding(
      hardestWords(history, [_pack]),
      history,
      [_pack, _pack],
    );

    expect(
      [for (final i in items) i.sentence.id],
      ['s002', 's008', 's001', 's004', 's007', 's009'],
    );
  });

  testWidgets('an empty history shows one sentence and Start', (tester) async {
    final s = _shell();
    await s.pump(tester);
    await _openProgress(tester);

    expect(
      find.text(
        'Your practice time and hardest words show here once you have '
        'practised.',
      ),
      findsOneWidget,
    );
    expect(find.text('Sentences passed'), findsNothing);

    await tester.tap(find.text('Start practice'));
    await tester.pump();
    await _startNow(tester);

    expect(s.session.startedToday, hasLength(1));
  });

  testWidgets('shows the week, the passes and the words, and speaks the chart', (
    tester,
  ) async {
    // A Saturday, so the spoken weekdays can be written out.
    final now = DateTime(2026, 12, 26, 14);
    await withClock(Clock.fixed(now), () async {
      final semantics = tester.ensureSemantics();
      // A copy of the pack must not count its passes twice.
      final s = _shell(
        packs: [_pack, _pack],
        stored: {
          'mastery.mastered.${_pack.id}': ['s001', 's002', 's003'],
        },
      );
      s.history = [
        _try(DateTime(2026, 12, 24, 9), 's001', seconds: 120),
        _try(now, 's002', unclear: 'conceived', seconds: 40),
        _try(now, 's002', unclear: 'conceived', seconds: 20),
      ];
      await s.pump(tester);
      await _openProgress(tester);

      expect(find.text('3 minutes in the last seven days'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          '3 minutes in the last seven days. Minutes by day: Sunday 0, '
          'Monday 0, Tuesday 0, Wednesday 0, Thursday 2, Friday 0, today 1.',
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Sentences passed\n3'), findsOneWidget);
      expect(find.bySemanticsLabel('conceived\n2 misses'), findsOneWidget);
      semantics.dispose();
    });
  });

  testWidgets('Practise these words runs their sentences, and Carry on too', (
    tester,
  ) async {
    final s = _shell(stored: {'today.minutes': 5});
    s.history = [_try(clock.now(), 's006', unclear: 'consecrate')];
    await s.pump(tester);
    await _openProgress(tester);

    await tester.tap(find.text('Practise these words'));
    await tester.pump();
    expect(find.text('Get ready'), findsOneWidget);
    await _startNow(tester);

    final run = (['${_pack.id}/s006'], const Duration(minutes: 5));
    expect(s.session.startedSentences.single.$1, run.$1);
    expect(s.session.startedSentences.single.$2, run.$2);
    expect(s.session.startedToday, isEmpty);

    s.session.end();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Carry on'));
    await tester.pump();
    await _startNow(tester);

    expect(s.session.startedSentences, hasLength(2));
    expect(s.session.startedSentences.last.$1, run.$1);
    expect(s.session.startedToday, isEmpty);
  });

  for (final (name, stored, key) in [
    ('Just repeat', {'scoring.enabled': false}, 'a-key'),
    ('no key', <String, Object>{}, null),
  ]) {
    testWidgets('with $name one sentence says words need Scored practice', (
      tester,
    ) async {
      final s = _shell(stored: stored);
      s.keys = MemoryKeys()..value = key;
      s.history = [_try(clock.now(), 's006', unclear: 'consecrate')];
      await s.pump(tester);
      await _openProgress(tester);

      expect(
        find.text(
          'Hardest words need Scored practice, which you can set up in '
          'Settings.',
        ),
        findsOneWidget,
      );
      expect(find.text('consecrate'), findsNothing);
      expect(find.text('Practise these words'), findsNothing);
    });
  }

  testWidgets('a try written after the result shows when Progress opens', (
    tester,
  ) async {
    final s = _shell();
    await s.pump(tester);
    await tester.tap(find.text('Start practice'));
    await tester.pump();
    await _startNow(tester);
    s.session.end();
    await tester.pumpAndSettle();

    s.history = [_try(clock.now(), 's006', unclear: 'consecrate')];
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await _openProgress(tester);

    expect(find.text('consecrate'), findsOneWidget);
  });
}
