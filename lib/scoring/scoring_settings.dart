import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the OpenRouter key is kept. The real one is Keystore-backed storage;
/// tests use memory.
abstract class KeyStore {
  Future<String?> read();
  Future<void> write(String key);
}

class SecureKeyStore implements KeyStore {
  SecureKeyStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _name = 'openrouter.key';

  @override
  Future<String?> read() => _storage.read(key: _name);

  @override
  Future<void> write(String key) => _storage.write(key: _name, value: key);
}

/// How a turn is practised: recorded and marked, recorded and played back, or
/// only given time.
enum PracticeMode { scored, hearYourself, justRepeat }

/// The OpenRouter key, how turns are practised, the pass mark and which
/// microphone records.
///
/// The key lives in Keystore-backed storage (kept out of Android's backups by
/// the manifest) and goes only to OpenRouter. A build can preset it with
/// `--dart-define=OPENROUTER_KEY=...` and point scoring elsewhere with
/// `--dart-define=OPENROUTER_URL=...`; those presets exist for the screen-off
/// check's stand-in server, since a key defined at build time is readable in
/// the APK. A saved key wins over the preset.
class ScoringSettings {
  ScoringSettings._(this._prefs, this._keys, this._key);

  /// Reads the saved key once; the getters below are then synchronous.
  ///
  /// A failed Keystore read counts as no saved key: it must not stop plain
  /// practice or the settings screen where the key can be entered again.
  ///
  /// A debug build also takes a key left in [importFile] (see
  /// [debugKeyImportFile]): it moves into the key store and the file is
  /// deleted, so a phone can be handed the key over USB without anyone typing
  /// it. Release builds never look for the file.
  static Future<ScoringSettings> load(
    SharedPreferences prefs,
    KeyStore keys, {
    File? importFile,
  }) async {
    var key = '';
    final imported = await _takeImport(importFile, keys);
    try {
      key = await keys.read() ?? '';
    } on Object catch (e) {
      debugPrint('[scoring] key store unreadable: ${e.runtimeType}');
    }
    return ScoringSettings._(prefs, keys, imported ?? key);
  }

  /// Where a debug build looks for a key to import; null in release builds.
  static Future<File?> debugKeyImportFile() async {
    if (!kDebugMode) return null;
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}/openrouter.key');
    } on Object catch (e) {
      debugPrint('[scoring] key import folder unavailable: ${e.runtimeType}');
      return null;
    }
  }

  /// A failed import must not stop plain practice or the settings screen, so
  /// every failure leaves the saved key as it was.
  static Future<String?> _takeImport(File? file, KeyStore keys) async {
    if (!kDebugMode || file == null) return null;
    try {
      if (!await file.exists()) return null;
      final key = (await file.readAsString()).trim();
      if (key.isNotEmpty) await keys.write(key);
      await file.delete();
      return key.isEmpty ? null : key;
    } on Object catch (e) {
      debugPrint('[scoring] key import failed: ${e.runtimeType}');
      return null;
    }
  }

  final SharedPreferences _prefs;
  final KeyStore _keys;
  String _key;

  static const _mode = 'practice.mode';

  /// The switch that preceded [_mode]: off meant just repeat.
  static const _enabled = 'scoring.enabled';
  static const _passScore = 'scoring.passScore';
  static const _phoneMic = 'scoring.phoneMic';
  static const _presetKey = String.fromEnvironment('OPENROUTER_KEY');
  static const _presetUrl = String.fromEnvironment('OPENROUTER_URL');
  static const _presetModel = String.fromEnvironment('OPENROUTER_MODEL');

  static const defaultPassScore = 70;
  static const minPassScore = 40;
  static const maxPassScore = 95;

  String get key => _key.isNotEmpty ? _key : _presetKey;
  bool get hasKey => key.isNotEmpty;

  /// Scored until the learner chooses otherwise.
  PracticeMode get mode =>
      PracticeMode.values.asNameMap()[_prefs.getString(_mode)] ??
      (_prefs.getBool(_enabled) == false
          ? PracticeMode.justRepeat
          : PracticeMode.scored);

  /// Whether turns are marked; [PracticeMode.scored] without a key repeats.
  bool get active => mode == PracticeMode.scored && hasKey;

  int get passScore => (_prefs.getInt(_passScore) ?? defaultPassScore)
      .clamp(minPassScore, maxPassScore);

  /// Record with the phone's own microphone instead of the earbuds', which
  /// keeps the earbuds out of their call mode while the learner speaks.
  bool get phoneMic => _prefs.getBool(_phoneMic) ?? false;

  String? get baseUrl => _presetUrl.isEmpty ? null : _presetUrl;
  String? get model => _presetModel.isEmpty ? null : _presetModel;

  /// Throws when the phone cannot store the key, leaving the old one in use.
  Future<void> setKey(String key) async {
    await _keys.write(key.trim());
    _key = key.trim();
  }

  Future<void> setMode(PracticeMode mode) =>
      _prefs.setString(_mode, mode.name);

  Future<void> setPassScore(int passScore) => _prefs.setInt(
        _passScore,
        passScore.clamp(minPassScore, maxPassScore),
      );

  Future<void> setPhoneMic(bool phoneMic) =>
      _prefs.setBool(_phoneMic, phoneMic);
}
