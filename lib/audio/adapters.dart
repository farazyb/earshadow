import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/ports.dart';
import '../pack/pack.dart';

class JustAudioClipPlayer implements ClipPlayer {
  final _player = AudioPlayer();

  @override
  Future<void> play(Pack pack, Sentence sentence) async {
    final path = pack.clipPath(sentence);
    if (pack.location.isAsset) {
      await _player.setAudioSource(AudioSource.asset(path));
    } else {
      await _player.setFilePath(path);
    }
    // just_audio's play() completes at the end of the clip or on pause/stop.
    await _player.play();
  }

  @override
  Future<void> stop() => _player.stop();

  Future<void> dispose() => _player.dispose();
}

class TtsCueSpeaker implements CueSpeaker {
  TtsCueSpeaker() : _tts = FlutterTts();

  final FlutterTts _tts;
  Future<void>? _ready;

  Future<void> _init() => _ready ??= () async {
        await _tts.awaitSpeakCompletion(true);
        await _tts.setSpeechRate(0.5);
      }();

  @override
  Future<void> speak(String text) async {
    await _init();
    await _tts.speak(text);
  }

  @override
  Future<void> stop() async {
    await _tts.stop();
  }
}

class PrefsProgressStore implements ProgressStore {
  PrefsProgressStore(this._prefs);

  final SharedPreferences _prefs;

  static String _key(String packId) => 'progress.$packId';
  static const _lastPack = 'lastPackId';

  @override
  Future<int?> loadIndex(String packId) async => _prefs.getInt(_key(packId));

  @override
  Future<void> saveIndex(String packId, int index) async {
    await _prefs.setInt(_key(packId), index);
  }

  @override
  Future<String?> loadLastPackId() async => _prefs.getString(_lastPack);

  @override
  Future<void> saveLastPackId(String packId) async {
    await _prefs.setString(_lastPack, packId);
  }
}
