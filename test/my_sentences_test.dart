// Intent (approved plan, "My sentences"): a name and one sentence per line
// become a normal sentence pack read by the phone's own voice, with no server.
// Text shared from another app is split at sentence ends, while a shared
// YouTube link still goes to the server. A failed clip leaves no half pack and
// is explained in one plain sentence.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/pack/my_sentences.dart';
import 'package:screenless_shadowing/pack/pack.dart';

import 'support/fake_voice.dart';

void main() {
  group('shared text', () {
    test('is cut at sentence ends, keeping titles, decimals and initials whole',
        () {
      expect(
        splitSentences(
          'Dr. Lee met J. Smith at 3.5 p.m. on Friday. Was it late? '
          'Not really! "See you," she said.',
        ),
        [
          'Dr. Lee met J. Smith at 3.5 p.m. on Friday.',
          'Was it late?',
          'Not really!',
          '"See you," she said.',
        ],
      );
    });

    test('joins the wrapped lines of a copied page and keeps listed lines apart',
        () {
      expect(
        splitSentences(
          'The meeting moved to the\nsmall room on the second floor.\n\n'
          '- Bring your laptop\n2. Print the agenda',
        ),
        [
          'The meeting moved to the small room on the second floor.',
          'Bring your laptop',
          'Print the agenda',
        ],
      );
    });

    test("drops the page link and quotes of a browser's shared selection", () {
      expect(
        sharedSentences(
          '"The library opens at nine. It closes at six."\n'
          ' https://example.org/hours#:~:text=The%20library',
        ),
        ['The library opens at nine.', 'It closes at six.'],
      );
    });

    test('is left to the server when it holds a YouTube link', () {
      expect(
        sharedSentences('Me at the zoo https://youtu.be/jNQXAC9IVRw'),
        isNull,
      );
    });

    test('opens nothing when it holds only a link', () {
      expect(sharedSentences('https://example.org/article'), isNull);
    });
  });

  group('a pack on the phone', () {
    late Directory files;
    late FakeVoice voice;
    late PhonePacks packs;

    setUp(() async {
      files = await Directory.systemTemp.createTemp('my-sentences');
      voice = FakeVoice();
      packs = PhonePacks(
        root: () => Directory('${files.path}/packs').create(),
        voice: voice,
        now: () => DateTime.fromMillisecondsSinceEpoch(1798300000000),
      );
    });

    tearDown(() => files.delete(recursive: true));

    List<String> left() => [
          for (final entry in files.listSync(recursive: true))
            if (entry is File) entry.path.substring(files.path.length + 1),
        ]..sort();

    test('holds each sentence with the length of its clip and no word timings',
        () async {
      final made = <int>[];
      await packs.save(
        ' At work ',
        ['Can we move the meeting?', 'Thanks for all your help today.'],
        onClip: made.add,
      );

      final folder = '${files.path}/packs/mine-1798300000000';
      final json = jsonDecode(File('$folder/manifest.json').readAsStringSync())
          as Map<String, dynamic>;
      final pack = Pack.fromJson(json, PackLocation.directory(folder));
      expect(pack.id, 'mine-1798300000000');
      expect(pack.title, 'At work');
      expect(pack.language, 'en');
      expect(pack.sentences.map((s) => s.text), [
        'Can we move the meeting?',
        'Thanks for all your help today.',
      ]);
      expect(pack.sentences.map((s) => s.durationMs), [1400, 1600]);
      expect(pack.sentences.expand((s) => s.words), isEmpty);
      for (final sentence in pack.sentences) {
        expect(File(pack.clipPath(sentence)).existsSync(), isTrue);
      }
      expect(made, [1, 2]);
      expect(Directory('${files.path}/pack-staging').listSync(), isEmpty);
    });

    test('is not saved at all when a clip fails, and says which', () async {
      voice.failsOn = 'Thanks for your help today.';

      await expectLater(
        packs.save('At work', [
          'Can we move the meeting?',
          'Thanks for your help today.',
        ]),
        throwsA(
          isA<SaveFailed>().having(
            (e) => e.message,
            'message',
            "The phone's voice could not read sentence 2, "
                'so nothing was saved.',
          ),
        ),
      );

      expect(left(), isEmpty);
    });

    test('clears what a save cut off by a killed app left behind', () async {
      await File('${files.path}/pack-staging/mine-1/clips/001.wav')
          .create(recursive: true);

      await packs.save('At work', ['Can we move the meeting?']);

      expect(left(), [
        'packs/mine-1798300000000/clips/001.wav',
        'packs/mine-1798300000000/manifest.json',
      ]);
    });

    test('is deleted from the phone when removed', () async {
      final pack = await packs.save('At work', ['Can we move the meeting?']);

      await packs.remove(pack);

      expect(left(), isEmpty);
    });
  });
}
