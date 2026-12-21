import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/ports.dart';
import '../pack/pack.dart';

class JustAudioClipPlayer implements ClipPlayer {
  final _player = AudioPlayer();

  @override
  Future<bool> play(Pack pack, Sentence sentence) async {
    final path = pack.clipPath(sentence);
    if (pack.location.isAsset) {
      await _player.setAudioSource(AudioSource.asset(path));
    } else {
      await _player.setFilePath(path);
    }
    // just_audio's play() returns at the end of the clip or on pause, but
    // leaves playing true after a clip ends, so the next clip would start by
    // itself while play() returned at once. Pausing here resets that. When
    // audio focus is refused play() never returns, hence the timeout.
    // An interrupted clip (call, other app, unplugged earbuds) is stopped, not
    // paused: playing is already false then, so pause() would return early and
    // leave just_audio's resume-when-the-interruption-ends flag set, and the
    // clip would restart by itself while the session shows paused.
    var timedOut = false;
    await _player.play().timeout(
          Duration(milliseconds: sentence.durationMs) +
              const Duration(seconds: 5),
          onTimeout: () => timedOut = true,
        );
    final completed =
        !timedOut && _player.processingState == ProcessingState.completed;
    if (completed) {
      await _player.pause();
    } else {
      await _player.stop();
    }
    return completed;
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
        // Cues are English words, so they must not follow the phone's own
        // speech language.
        await _tts.setLanguage('en-US');
        await _tts.setSpeechRate(0.5);
      }();

  @override
  Future<void> speak(String text) async {
    await _init();
    // flutter_tts never completes speak() after an engine error, so a cue
    // that overruns its expected length is dropped rather than hanging.
    await _tts.speak(text).timeout(
          Duration(seconds: 5, milliseconds: text.length * 150),
          onTimeout: () => _tts.stop(),
        );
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
