// Intent (the task "Give new sentences a meaning and a slow play first"): the
// meaning is translated on the phone, downloaded once on Wi-Fi and saved per
// sentence; it is spoken by the phone's voice for that language and English
// cues switch the voice back; the player's timeout allows for the slow play.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/audio/adapters.dart';
import 'package:screenless_shadowing/meaning/meaning_models.dart';
import 'package:screenless_shadowing/meaning/saved_meanings.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/review/review_book.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_translator.dart';
import 'support/fakes.dart';
import 'support/scoring_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  final pack = bundledPack('everyday');
  final first = PracticeItem(pack, pack.sentences.first);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  MeaningModels models(FakeTranslator translator) =>
      MeaningModels(translator: translator, hasVoice: (_) async => true);

  test(
    'a meaning is translated once and kept, until the pack is removed',
    () async {
      final translator = FakeTranslator()..models.add('es');
      final meanings = SavedMeanings(prefs, 'es', models(translator));
      expect(await meanings.of(first), 'es: Good morning.');

      // A later session, with the model since deleted from the phone.
      translator.models.clear();
      final later = SavedMeanings(prefs, 'es', models(translator));
      expect(await later.of(first), 'es: Good morning.');
      expect(translator.translated, ['Good morning.']);

      await ReviewBook(prefs, mastery: MemoryMastery()).forget(pack.id);
      expect(await later.of(first), isNull);
    },
  );

  test(
    'a sentence whose text changed under the same id is translated again',
    () async {
      final translator = FakeTranslator()..models.add('es');
      final meanings = SavedMeanings(prefs, 'es', models(translator));
      await meanings.of(first);
      final remade = PracticeItem(
        pack,
        Sentence(
          id: first.sentence.id,
          text: pack.sentences[1].text,
          audio: first.sentence.audio,
          durationMs: first.sentence.durationMs,
          words: const [],
        ),
      );

      expect(await meanings.of(remade), 'es: How are you today?');
    },
  );

  test('a model is downloaded once while it is on its way, and again after a '
      'failure', () async {
    final translator = FakeTranslator()
      ..downloadGate = Completer<void>()
      ..downloadFails = StateError('no network');
    final m = models(translator);

    final waiting = m.want('es');
    await pumpEventQueue();
    await m.want('es');
    expect(m.state('es'), ModelState.downloading);
    translator.downloadGate!.complete();
    await waiting;
    expect(m.state('es'), ModelState.missing);
    expect(translator.downloads, ['es']);

    translator
      ..downloadGate = null
      ..downloadFails = null;
    await m.want('es');
    expect(m.state('es'), ModelState.ready);
    expect(translator.downloads, ['es', 'es']);
  });

  test(
    'the voice switches to the meaning\'s language and back to English',
    () async {
      const channel = MethodChannel('flutter_tts');
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setLanguage' || call.method == 'speak') {
          final argument = call.arguments;
          calls.add(
            '${call.method} ${argument is Map ? argument['text'] : argument}',
          );
        }
        return 1;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final speaker = TtsCueSpeaker();

      await speaker.speak('New sentence.');
      await speaker.speak('Buenos días.', language: 'es');
      await speaker.speak('Sentence 2.');

      expect(calls, [
        'setLanguage en-US',
        'speak New sentence.',
        'setLanguage es',
        'speak Buenos días.',
        'setLanguage en-US',
        'speak Sentence 2.',
      ]);
    },
  );

  test('a slowed clip is given its longer length before it is given up', () {
    // 6 s at 75% speed lasts 8 s, plus the 5 s of slack.
    expect(
      clipTimeout(const Duration(seconds: 6), 0.75),
      const Duration(seconds: 13),
    );
    expect(
      clipTimeout(const Duration(seconds: 6), 1),
      const Duration(seconds: 11),
    );
  });
}
