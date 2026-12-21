import 'package:shared_preferences/shared_preferences.dart';

/// Where the processing service is and the token it wants.
///
/// A build can preset both with `--dart-define=SERVICE_URL=... --dart-define=
/// SERVICE_TOKEN=...`, which the owner's own install uses so nothing has to be
/// typed on the phone; saved values win over the preset.
class ServiceSettings {
  ServiceSettings(this._prefs);

  final SharedPreferences _prefs;

  static const _url = 'service.url';
  static const _token = 'service.token';
  static const _presetUrl = String.fromEnvironment('SERVICE_URL');
  static const _presetToken = String.fromEnvironment('SERVICE_TOKEN');

  String get url => _prefs.getString(_url) ?? _presetUrl;
  String get token => _prefs.getString(_token) ?? _presetToken;

  bool get isConfigured => url.isNotEmpty && token.isNotEmpty;

  Future<void> save(String url, String token) async {
    await _prefs.setString(_url, url.trim());
    await _prefs.setString(_token, token.trim());
  }
}
