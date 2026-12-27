import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../engine/ports.dart';
import '../pack/pack.dart';
import 'meaning_models.dart';
import 'meaning_settings.dart';

const _prefix = 'meanings.';

/// Translates a sentence once and keeps the result per pack and sentence.
class SavedMeanings implements Meanings {
  SavedMeanings(this._prefs, this.language, this._models);

  final SharedPreferences _prefs;
  final MeaningModels _models;

  @override
  final String language;

  String get _name => meaningLanguages[language]!;

  @override
  String get missingNotice =>
      'No $_name meanings yet. The download needs Wi-Fi.';

  @override
  String get silentNotice =>
      'This phone has no $_name voice, so meanings are only on the screen.';

  @override
  Future<bool> hasVoice() => _models.hasVoice(language);

  @override
  Future<String?> of(PracticeItem item) async {
    final key = '$_prefix$language.${item.pack.id}';
    final id = item.sentence.id;
    final text = item.sentence.text;
    final saved = _read(key)[id];
    // The text is kept with its meaning: a pack made again may reuse the id.
    if (saved != null && saved[0] == text) return saved[1];
    if (!await _models.translator.hasModel(language)) {
      // Not waited for: without Wi-Fi it takes as long as Wi-Fi is away.
      unawaited(_models.want(language));
      return null;
    }
    final meaning = (await _models.translator.translate(text, language)).trim();
    if (meaning.isEmpty) return null;
    // Read again, since other sentences were saved meanwhile.
    await _prefs.setString(
      key,
      jsonEncode({
        ..._read(key),
        id: [text, meaning],
      }),
    );
    return meaning;
  }

  Map<String, List<String>> _read(String key) {
    final saved = _prefs.getString(key);
    if (saved == null) return {};
    return {
      for (final e in (jsonDecode(saved) as Map<String, dynamic>).entries)
        e.key: (e.value as List<dynamic>).cast<String>(),
    };
  }

  /// Drops the saved meanings of a pack that was removed, in every language.
  static Future<void> forget(SharedPreferences prefs, String packId) async {
    for (final language in meaningLanguages.keys) {
      await prefs.remove('$_prefix$language.$packId');
    }
  }
}
