// Intent (the task "Add the daily session with spaced review"): a passed
// sentence returns after 1, 3, 7 and 21 days; a pass within two tries moves one
// step up, three or more tries or a skip puts it back to 1 day, and after the
// 21-day pass it is done; due sentences come first, most overdue first, then
// new ones in pack order; sentences already passed count as passed and return
// spread over seven days; "new" means never practised; the history holds one
// record per try (time, pack, sentence, marks, unclear word, seconds; no
// sound, no key) in private storage.
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/review/history.dart';
import 'package:screenless_shadowing/review/review_book.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

final _pack = threeSentencePack();
final _start = DateTime(2026, 3, 2, 21, 30);

PracticeItem _item(int i, [Pack? pack]) =>
    PracticeItem(pack ?? _pack, (pack ?? _pack).sentences[i]);

/// Runs [body] as if it were [day] days after the first.
Future<T> _on<T>(int day, Future<T> Function() body) => withClock(
  Clock.fixed(DateTime(_start.year, _start.month, _start.day + day, 8)),
  body,
);

Future<ReviewBook> _book({
  MemoryMastery? mastery,
  PracticeHistory? history,
  List<Pack>? packs,
}) async {
  final book = ReviewBook(
    await SharedPreferences.getInstance(),
    mastery: mastery ?? MemoryMastery(),
    history: history,
  );
  await book.load(packs ?? [_pack]);
  return book;
}

/// One day's practice of the first sentence: [tries] marked attempts, then a
/// pass.
Future<void> _pass(ReviewBook book, {int tries = 1}) async {
  for (var i = 0; i < tries; i++) {
    await book.tried(
      _item(0),
      took: const Duration(seconds: 8),
      marks: i == tries - 1 ? goodAttempt : weakAttempt,
    );
  }
  await book.passed(_item(0));
}

/// The days within 40 on which the first sentence is ready, passing it each
/// time it is.
Future<List<int>> _daysBack(int Function(int day) tries) async {
  final days = <int>[];
  for (var day = 0; day <= 40; day++) {
    await _on(day, () async {
      final book = await _book();
      final ready = book.ready([_pack]).inOrder.map((i) => i.key);
      if (!ready.contains(_item(0).key)) return;
      days.add(day);
      await _pass(book, tries: tries(day));
    });
  }
  return days;
}

List<String> _keys(Iterable<PracticeItem> items) => [
  for (final i in items) i.sentence.id,
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('passed within two tries it returns after 1, 3, 7 and 21 days, then '
      'is done', () async {
    expect(await _daysBack((_) => 2), [0, 1, 4, 11, 32]);
  });

  test('a third try on its day puts it back to 1 day', () async {
    // Three tries on day 4: back on day 5, and from there 3, 7 and 21 again.
    expect(
      await _daysBack((day) => day == 4 ? 3 : 1),
      [0, 1, 4, 5, 8, 15, 36],
    );
  });

  test('a skip brings it back tomorrow and starts the waits over', () async {
    await _on(0, () async => _pass(await _book()));
    await _on(1, () async => _pass(await _book()));
    await _on(4, () async {
      final book = await _book();
      await book.skipped(_item(0));
      expect(book.backTomorrow(_item(0)), isTrue);
    });

    await _on(5, () async {
      final book = await _book();
      expect(_keys(book.ready([_pack]).due), ['s1']);
      await _pass(book);
    });
    // One step up from 1 day is 3.
    await _on(7, () async {
      expect((await _book()).ready([_pack]).due, isEmpty);
    });
    await _on(8, () async {
      expect(_keys((await _book()).ready([_pack]).due), ['s1']);
    });
  });

  test('a pass before it is due leaves the next day alone', () async {
    await _on(0, () async {
      final book = await _book();
      await _pass(book);
      await _pass(book);
    });

    await _on(1, () async {
      expect(_keys((await _book()).ready([_pack]).due), ['s1']);
    });
  });

  test('due sentences come first, most overdue first, then new ones in pack '
      'order', () async {
    final other = Pack(
      id: 'other',
      title: 'Other',
      language: 'en',
      license: 'test',
      location: const PackLocation.directory('/packs/other'),
      sentences: threeSentencePack().sentences,
    );
    await _on(0, () async {
      final book = await _book(packs: [_pack, other]);
      await book.passed(_item(2, other));
    });
    await _on(2, () async {
      final book = await _book(packs: [_pack, other]);
      await book.passed(_item(1));
    });

    await _on(3, () async {
      final book = await _book(packs: [_pack, other]);
      expect(
        [for (final i in book.ready([_pack, other]).inOrder) i.key],
        // Due on day 1 and day 3, then the four never practised.
        [
          'other/s3',
          'three/s2',
          'three/s1',
          'three/s3',
          'other/s1',
          'other/s2',
        ],
      );
    });
  });

  test('only a sentence never practised is new', () async {
    await _on(0, () async {
      final book = await _book();
      expect(book.isNew(_item(0)), isTrue);

      // Heard and not passed: not new, and still ready today.
      await book.tried(_item(0), took: const Duration(seconds: 6));

      expect(book.isNew(_item(0)), isFalse);
      expect(_keys((await _book()).ready([_pack]).due), ['s1']);
    });
  });

  test('sentences passed before there was a schedule return over the next '
      'seven days', () async {
    final pack = Pack(
      id: 'nine',
      title: 'Nine',
      language: 'en',
      license: 'test',
      location: const PackLocation.directory('/packs/nine'),
      sentences: [
        for (var i = 1; i <= 9; i++)
          Sentence(
            id: 's$i',
            text: 'Sentence $i.',
            audio: '$i.wav',
            durationMs: 3000,
            words: const [],
          ),
      ],
    );
    final mastery = MemoryMastery();
    for (var i = 1; i <= 8; i++) {
      await mastery.save('nine', 's$i', Mastery.mastered);
    }
    await mastery.save('nine', 's9', Mastery.skipped);

    await _on(0, () async {
      final book = await _book(mastery: mastery, packs: [pack]);
      // Only the skipped one, which was never passed, is ready at once.
      expect(_keys(book.ready([pack]).inOrder), ['s9']);
    });

    final returned = <int, int>{};
    for (var day = 1; day <= 8; day++) {
      await _on(day, () async {
        final book = await _book(mastery: mastery, packs: [pack]);
        returned[day] = book.ready([pack]).due.length - 1;
      });
    }
    expect(returned, {1: 2, 2: 3, 3: 4, 4: 5, 5: 6, 6: 7, 7: 8, 8: 8});
  });

  group('history', () {
    late Directory dir;
    late File file;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('history');
      file = File('${dir.path}/history.jsonl');
    });
    tearDown(() => dir.delete(recursive: true));

    test('each try is one record of what it was, and nothing else', () async {
      await _on(0, () async {
        final book = await _book(history: FileHistory(file));
        await book.tried(
          _item(1),
          took: const Duration(milliseconds: 8840),
          marks: weakAttempt,
          unclearWord: 'station',
        );
        await book.tried(_item(1), took: const Duration(seconds: 6));
      });

      final lines = [
        for (final line in await file.readAsLines())
          if (line.isNotEmpty) jsonDecode(line),
      ];
      final time = DateTime(2026, 3, 2, 8).toUtc().toIso8601String();
      expect(lines, [
        {
          'time': time,
          'pack': 'three',
          'sentence': 's2',
          'seconds': 8.8,
          'vocabulary': 70,
          'pronunciation': 48,
          'fluency': 68,
          'unclear': 'station',
        },
        {'time': time, 'pack': 'three', 'sentence': 's2', 'seconds': 6.0},
      ]);
    });

    // A process killed mid-write leaves half a line.
    test('a cut-off record costs only itself', () async {
      await file.writeAsString('{"time":"2026-03-0');
      final history = FileHistory(file);

      await history.add(
        TryRecord(time: _start, packId: 'three', sentenceId: 's1', seconds: 5),
      );

      final read = await history.load();
      expect([for (final r in read) r.sentenceId], ['s1']);
      expect(read.single.time, _start);
    });

    test('forgetting a pack removes its tries and its schedule', () async {
      final history = FileHistory(file);
      await _on(0, () async {
        final book = await _book(history: history);
        await book.tried(_item(0), took: const Duration(seconds: 6));
        await history.add(
          TryRecord(time: _start, packId: 'kept', sentenceId: 'a', seconds: 1),
        );

        await book.forget('three');

        expect([for (final r in await history.load()) r.packId], ['kept']);
        expect((await _book()).isNew(_item(0)), isTrue);
      });
    });
  });
}
