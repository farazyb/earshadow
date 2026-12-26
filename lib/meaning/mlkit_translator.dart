import 'package:google_mlkit_translation/google_mlkit_translation.dart';

import 'translator.dart';

/// Google's translator that runs on the phone. The text stays on it; the
/// library sends Google usage and device measurements of its own.
class MlKitTranslator implements Translator {
  final _models = OnDeviceTranslatorModelManager();
  OnDeviceTranslator? _translator;

  @override
  Future<bool> hasModel(String language) => _models.isModelDownloaded(language);

  @override
  Future<void> download(String language) async {
    if (!await _models.downloadModel(language, isWifiRequired: true)) {
      throw StateError('The $language model was not downloaded');
    }
  }

  @override
  Future<String> translate(String text, String language) async {
    final target = BCP47Code.fromRawValue(language)!;
    var translator = _translator;
    if (translator?.targetLanguage != target) {
      await translator?.close();
      translator = _translator = OnDeviceTranslator(
        sourceLanguage: TranslateLanguage.english,
        targetLanguage: target,
      );
    }
    return translator!.translateText(text);
  }
}
