import 'dart:async';
import 'dart:io';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/ports.dart';
import '../pack/pack.dart';

/// How long a play may take before it is given up. A slowed clip lasts longer
/// than its own length.
Duration clipTimeout(Duration clip, double speed) =>
    clip * (1 / speed) + const Duration(seconds: 5);

const _takeName = 'attempt.wav';
const _tryName = 'try.wav';

/// Deletes what a process that ended mid-turn left of the learner's voice.
Future<void> forgetLeftTries([Directory? tempDir]) async {
  final dir = tempDir ?? await getTemporaryDirectory();
  for (final name in [_takeName, _tryName]) {
    await _delete(File('${dir.path}/$name'));
  }
}

/// Gone already is as good as deleted.
Future<void> _delete(File file) async {
  try {
    await file.delete();
  } on PathNotFoundException {
    return;
  }
}

class JustAudioClipPlayer implements ClipPlayer {
  JustAudioClipPlayer({this.tempDir});

  final Directory? tempDir;
  final _player = AudioPlayer();

  /// Counts [stop] calls, so that a try still being loaded is not started.
  var _stops = 0;

  /// The file of the try being played.
  File? _try;

  @override
  Future<bool> play(Pack pack, Sentence sentence, {double speed = 1}) async {
    // The player keeps its speed from clip to clip, so each play sets it.
    await _player.setSpeed(speed);
    final path = pack.clipPath(sentence);
    if (pack.location.isAsset) {
      await _player.setAudioSource(AudioSource.asset(path));
    } else {
      await _player.setFilePath(path);
    }
    return _playLoaded(
      clipTimeout(Duration(milliseconds: sentence.durationMs), speed),
    );
  }

  // just_audio plays a file or a URL, so the take goes to a file for as long as
  // it plays. The loopback server a byte source would need is open to every
  // app on the phone.
  @override
  Future<bool> playRecording(List<int> wav) async {
    final stops = _stops;
    final dir = tempDir ?? await getTemporaryDirectory();
    final file = File('${dir.path}/$_tryName');
    _try = file;
    try {
      await file.writeAsBytes(wav, flush: true);
      if (stops != _stops) return false;
      await _player.setSpeed(1);
      final length = await _player.setFilePath(file.path);
      if (stops != _stops) return false;
      return await _playLoaded(clipTimeout(length ?? _longestTake, 1));
    } on Object {
      // A stop can fail the load it interrupts.
      if (stops != _stops) return false;
      rethrow;
    } finally {
      await _delete(file);
    }
  }

  static const _longestTake = Duration(seconds: 40);

  Future<bool> _playLoaded(Duration timeout) async {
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
      timeout,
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
  Future<void> stop() async {
    _stops++;
    await _player.stop();
    // Not left to the playback's own end, which a refused audio focus delays.
    final left = _try;
    if (left != null) await _delete(left);
  }

  Future<void> dispose() => _player.dispose();
}

class TtsCueSpeaker implements CueSpeaker {
  TtsCueSpeaker() : _tts = FlutterTts();

  final FlutterTts _tts;
  Future<void>? _ready;
  String? _language;

  Future<void> _init() => _ready ??= () async {
    await _tts.awaitSpeakCompletion(true);
    await _tts.setSpeechRate(0.5);
  }();

  /// Whether the phone has a voice for [language], asked each time: one can be
  /// installed while the app is open.
  Future<bool> speaks(String language) async {
    try {
      return await _tts.isLanguageAvailable(language) == true;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> speak(String text, {String? language}) async {
    await _init();
    // Cues are English words, so they must not follow the phone's own
    // speech language, nor the language of the meaning said before them.
    final wanted = language ?? 'en-US';
    if (wanted != _language) {
      await _tts.setLanguage(wanted);
      _language = wanted;
    }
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
        // The default takes audio focus and pauses the recording when the
        // session's own turn tone takes it back.
        audioInterruption: AudioInterruptionMode.none,
        androidConfig: phoneMic
            ? const AndroidRecordConfig(
                manageBluetooth: false,
                audioSource: AndroidAudioSource.mic,
              )
            : const AndroidRecordConfig(),
      ),
      path: '${dir.path}/$_takeName',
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
      // The learner's voice stays on disk no longer than it takes to read.
      await _delete(file);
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
