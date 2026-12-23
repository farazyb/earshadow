import 'package:shared_preferences/shared_preferences.dart';

/// The OpenRouter key and whether attempts are scored.
///
/// The key lives in the app's private preferences on the phone and goes only
/// to OpenRouter. A build can preset it with `--dart-define=OPENROUTER_KEY=...`
/// and point it elsewhere with `--dart-define=OPENROUTER_URL=...` (the
/// screen-off check uses a stand-in server); a saved key wins over the preset.
class ScoringSettings {
  ScoringSettings(this._prefs);

  final SharedPreferences _prefs;

  static const _key = 'scoring.key';
  static const _enabled = 'scoring.enabled';
  static const _presetKey = String.fromEnvironment('OPENROUTER_KEY');
  static const _presetUrl = String.fromEnvironment('OPENROUTER_URL');
  static const _presetModel = String.fromEnvironment('OPENROUTER_MODEL');

  String get key => _prefs.getString(_key) ?? _presetKey;
  bool get hasKey => key.isNotEmpty;

  /// The switch is on until the learner turns it off; scoring still needs a key.
  bool get enabled => _prefs.getBool(_enabled) ?? true;
  bool get active => enabled && hasKey;

  String? get baseUrl => _presetUrl.isEmpty ? null : _presetUrl;
  String? get model => _presetModel.isEmpty ? null : _presetModel;

  Future<void> save({required String key, required bool enabled}) async {
    await _prefs.setString(_key, key.trim());
    await _prefs.setBool(_enabled, enabled);
  }
}
