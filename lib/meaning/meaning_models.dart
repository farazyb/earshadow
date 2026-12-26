import 'package:flutter/foundation.dart';

import 'translator.dart';

/// Where a language's translation model stands.
enum ModelState { unknown, downloading, ready, missing }

/// The translation models and voices of the phone, as the screens and the
/// session see them. One per app, so a download is asked for only once.
class MeaningModels extends ChangeNotifier {
  MeaningModels({required this.translator, required this.hasVoice, this.log});

  final Translator translator;

  /// Whether the phone can speak a language.
  final Future<bool> Function(String language) hasVoice;
  final void Function(String)? log;

  final _states = <String, ModelState>{};

  ModelState state(String language) => _states[language] ?? ModelState.unknown;

  /// Downloads the model unless it is there or on its way. Never throws: a
  /// model that cannot be had is left [ModelState.missing].
  Future<void> want(String language) async {
    if (state(language) == ModelState.downloading) return;
    try {
      if (await translator.hasModel(language)) {
        _set(language, ModelState.ready);
        return;
      }
      _set(language, ModelState.downloading);
      await translator.download(language);
      _set(language, ModelState.ready);
    } on Object catch (e) {
      log?.call('model download failed: ${e.runtimeType}');
      _set(language, ModelState.missing);
    }
  }

  void _set(String language, ModelState state) {
    if (_states[language] == state) return;
    _states[language] = state;
    notifyListeners();
  }
}
