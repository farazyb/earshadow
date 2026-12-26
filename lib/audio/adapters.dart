import 'dart:async';
import 'dart:io';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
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
      Duration(milliseconds: sentence.durationMs) + const Duration(seconds: 5),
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
    await _tts
        .speak(text)
        .timeout(
          Duration(seconds: 5, milliseconds: text.length * 150),
          onTimeout: () => _tts.stop(),
        );
  }

  @override
  Future<void> stop() async {
    await _tts.stop();
  }

  /// Writes [text], in the voice of the cues, to a sound file at [path].
  Future<void> writeToFile(String text, String path) async {
    await _init();
    await _tts.awaitSynthCompletion(true);
    // The plugin never answers a synthesis that failed: it only reports the
    // error, or says nothing at all, and takes no other one until stopped.
    final failed = Completer<Object?>();
    _tts.setErrorHandler((message) {
      if (!failed.isCompleted) failed.completeError(StateError('$message'));
    });
    try {
      final result = await Future.any<Object?>([
        _tts.synthesizeToFile(text, path, true),
        failed.future,
      ]).timeout(
        Duration(seconds: 15, milliseconds: text.length * 100),
      );
      if (result != 1) throw StateError('The voice did not write the file');
    } on Object {
      await _tts.stop();
      rethrow;
    } finally {
      _tts.setErrorHandler((_) {});
    }
  }
}

class PrefsProgressStore implements ProgressStore {
  PrefsProgressStore(this._prefs);

  final SharedPreferences _prefs;

  static String _key(String packId) => 'progress.$packId';
  static const _lastPack = 'lastPackId';

  @override
  Future<int?> loadIndex(String packId) async => _prefs.getInt(_key(packId));

  /// Drops everything kept about a removed pack.
  Future<void> forget(String packId) async {
    await _prefs.remove(_key(packId));
    if (_prefs.getString(_lastPack) == packId) await _prefs.remove(_lastPack);
  }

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

/// Records the microphone to a temporary WAV file and returns its bytes.
class MicAttemptRecorder implements AttemptRecorder {
  MicAttemptRecorder({
    AudioRecorder? recorder,
    this.tempDir,
    this.phoneMic = false,
  }) : _recorder = recorder ?? AudioRecorder();

  final AudioRecorder _recorder;
  final Directory? tempDir;

  /// Records with the phone's own microphone and leaves the earbuds' call
  /// link alone; otherwise record's default may switch the earbuds to it.
  final bool phoneMic;

  /// Loudest level, in dBFS, that still counts as quiet; a take that never
  /// rises above it is not scored. Room noise and the hiss of earbud
  /// microphones sit well below it; speech sits above. Chosen without a spoken
  /// trial on a phone, so it is the first thing to tune.
  static const voiceFloorDb = -35.0;

  final _voice = StreamController<bool>.broadcast();
  StreamSubscription<Amplitude>? _levels;

  @override
  Stream<bool> get voice => _voice.stream;

  @override
  Future<void> start() async {
    final dir = tempDir ?? await getTemporaryDirectory();
    await _recorder.start(
      RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
        androidConfig: phoneMic
            ? const AndroidRecordConfig(
                manageBluetooth: false,
                audioSource: AndroidAudioSource.mic,
              )
            : const AndroidRecordConfig(),
      ),
      path: '${dir.path}/attempt.wav',
    );
    await _levels?.cancel();
    _levels = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 100))
        .listen((a) => _voice.add(a.current > voiceFloorDb));
  }

  @override
  Future<List<int>?> stop() async {
    await _levels?.cancel();
    final path = await _recorder.stop();
    if (path == null) return null;
    final file = File(path);
    try {
      return await file.readAsBytes();
    } finally {
      // The learner's voice is not kept after it is scored.
      if (await file.exists()) await file.delete();
    }
  }

  @override
  Future<void> cancel() async {
    await _levels?.cancel();
    // Also with no take running: record keeps the earbuds' call link up after
    // stop and drops it only here.
    await _recorder.cancel();
  }
}

class PrefsMasteryStore implements MasteryStore {
  PrefsMasteryStore(this._prefs);

  final SharedPreferences _prefs;

  static String _key(String packId, Mastery m) => 'mastery.${m.name}.$packId';

  /// Drops the marks of a removed pack.
  Future<void> forget(String packId) async {
    for (final mark in Mastery.values) {
      await _prefs.remove(_key(packId, mark));
    }
  }

  @override
  Future<Map<String, Mastery>> load(String packId) async => {
        for (final id in _prefs.getStringList(_key(packId, Mastery.skipped)) ??
            const <String>[])
          id: Mastery.skipped,
        for (final id in _prefs.getStringList(_key(packId, Mastery.mastered)) ??
            const <String>[])
          id: Mastery.mastered,
      };

  @override
  Future<void> save(String packId, String sentenceId, Mastery mastery) async {
    // A sentence in both lists reads back as mastered, so a pass after a skip
    // needs no clean-up of the skipped list.
    final key = _key(packId, mastery);
    final ids = _prefs.getStringList(key) ?? [];
    if (!ids.contains(sentenceId)) {
      await _prefs.setStringList(key, [...ids, sentenceId]);
    }
  }
}
