// The plugin marks its output types experimental; nothing else says whether
// the microphone can hear what the phone plays.
// ignore_for_file: experimental_member_use
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../engine/ports.dart';
import '../voice/command_ear.dart';
import '../voice/voice_command.dart';
import 'app_voice.dart';
import 'phrase_spotter.dart';
import 'speech_reader.dart';

/// Both recognisers take 16 kHz mono.
const _sampleRate = 16000;

/// Debug builds, and builds made with --dart-define=TRIAL=true, log what each
/// stretch of speech was taken for.
const _trial = kDebugMode || bool.fromEnvironment('TRIAL');

/// What the session says when the build holds no second recogniser.
const spotterAloneNotice =
    'The second listener is not in this build, so commands are heard less '
    'often. The earbud button still works.';

/// Outputs the microphone does not hear.
const _private = {
  AudioDeviceType.wiredHeadset,
  AudioDeviceType.wiredHeadphones,
  AudioDeviceType.bluetoothSco,
  AudioDeviceType.bluetoothA2dp,
  AudioDeviceType.usbAudio,
  AudioDeviceType.hearingAid,
  // Android's Bluetooth LE types, among others, have no name of their own here.
  AudioDeviceType.unknown,
};

/// Listens to the microphone for the wake word and a command, entirely on the
/// phone. [CommandEar] decides; this feeds it and installs its models.
class SherpaCommandListener implements CommandListener {
  SherpaCommandListener({
    required this.session,
    required this.appVoice,
    this.log,
    AudioRecorder? recorder,
  }) : _recorder = recorder ?? AudioRecorder();

  final SessionView session;
  final AppVoice appVoice;
  final void Function(String)? log;
  final AudioRecorder _recorder;
  final _commands = StreamController<VoiceCommand>.broadcast();
  final _misses = StreamController<bool>.broadcast();

  SherpaPhraseSpotter? _spotter;
  MoonshineReader? _reader;
  CommandEar? _ear;
  StreamSubscription<Uint8List>? _mic;
  StreamSubscription<bool>? _speaking;
  StreamSubscription<void>? _devices;
  int? _pending;
  var _deaf = false;
  String? _notice;
  var _stopped = false;

  @override
  Stream<VoiceCommand> get commands => _commands.stream;

  @override
  set deaf(bool value) {
    _deaf = value;
    _ear?.deaf = value;
  }

  @override
  Stream<bool> get misses => _misses.stream;

  @override
  String? get notice => _notice;

  @override
  Future<void> start() async {
    if (_mic != null) return;
    if (!await _recorder.hasPermission()) {
      throw StateError('Microphone permission was refused');
    }
    final assets = (await AssetManifest.loadFromAssetBundle(
      rootBundle,
    )).listAssets().toSet();
    final dir = await _install('assets/voice', 'voice-model-5', spotterFiles);
    sherpa.initBindings();
    final spotter = _spotter = SherpaPhraseSpotter(dir);
    final ear = _ear = CommandEar(
      spotter: spotter,
      session: session,
      onCommand: (c) {
        if (!_commands.isClosed) _commands.add(c);
      },
      onMiss: (hint) {
        if (!_misses.isClosed) _misses.add(hint);
      },
      log: log,
      trace: _trial ? log : null,
    )..deaf = _deaf;
    _speaking = appVoice.speaking.listen(ear.appSpeaking);
    await _watchOutputs(ear);
    // Loaded behind the microphone: the spotter hears commands meanwhile.
    if ([
      ...readerFiles,
      'model.txt',
    ].every((f) => assets.contains('assets/second_listener/$f'))) {
      unawaited(_loadReader(ear));
    } else {
      _notice = spotterAloneNotice;
      log?.call('voice second listener is not in this build');
    }
    // AndroidRecordConfig.manageBluetooth is off: starting a Bluetooth
    // headset's call channel would drop the playback to phone-call quality.
    // audioInterruption is none because the plugin otherwise takes audio focus
    // and pauses the microphone as soon as the session's own sentence plays.
    final audio = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _sampleRate,
        numChannels: 1,
        audioInterruption: AudioInterruptionMode.none,
        // The default pauses for good when the microphone in use goes away,
        // such as an unplugged headset, and then "Coach, resume" is not heard.
        audioRouteChange: AudioRouteChangeMode.follow,
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceRecognition,
          manageBluetooth: false,
        ),
      ),
    );
    _mic = audio.listen(_onAudio);
    log?.call('voice listening');
  }

  Future<void> _loadReader(CommandEar ear) async {
    try {
      final model = await rootBundle.loadString(
        'assets/second_listener/model.txt',
        cache: false,
      );
      final dir = await _install(
        'assets/second_listener',
        'second-listener-${model.trim()}-1',
        readerFiles,
      );
      final reader = await MoonshineReader.start(dir);
      if (_stopped) {
        reader.close();
        return;
      }
      ear.reader = _reader = reader;
      log?.call('voice second listener ready');
    } on Object catch (e) {
      log?.call('voice second listener failed: $e');
    }
  }

  /// With the loudspeaker in use the microphone hears the app's own voice.
  Future<void> _watchOutputs(CommandEar ear) async {
    try {
      final audio = await AudioSession.instance;
      Future<void> look() async {
        try {
          final outputs = await audio.getDevices(includeInputs: false);
          ear.loudspeaker = !outputs.any((d) => _private.contains(d.type));
        } on Object {
          // An output type the plugin does not know: assume earbuds, so the
          // learner is heard.
          ear.loudspeaker = false;
        }
        log?.call('voice loudspeaker=${ear.loudspeaker}');
      }

      _devices = audio.devicesChangedEventStream.listen((_) => look());
      await look();
    } on Object catch (e) {
      log?.call('voice outputs unknown: ${e.runtimeType}');
    }
  }

  /// Whether a recorded try is in fact something said to the app. [wav] is the
  /// recorder's 16 kHz mono 16-bit file.
  Future<bool> holdsCommand(List<int> wav, String sentence) async {
    final ear = _ear;
    if (ear == null) return false;
    try {
      return await ear.holdsCommand(_samples(wav), sentence);
    } on Object catch (e) {
      log?.call('voice take check failed: ${e.runtimeType}');
      return false;
    }
  }

  static Float32List _samples(List<int> wav) {
    // Chunks are walked by name: recorders put extra chunks before the data.
    final bytes = ByteData.sublistView(Uint8List.fromList(wav));
    var at = 12;
    while (at + 8 <= bytes.lengthInBytes) {
      final size = bytes.getUint32(at + 4, Endian.little);
      if (String.fromCharCodes(wav, at, at + 4) == 'data') {
        final end = (at + 8 + size).clamp(0, bytes.lengthInBytes);
        return Float32List.fromList([
          for (var i = at + 8; i + 1 < end; i += 2)
            bytes.getInt16(i, Endian.little) / 32768.0,
        ]);
      }
      at += 8 + size + (size.isOdd ? 1 : 0);
    }
    return Float32List(0);
  }

  void _onAudio(Uint8List bytes) {
    final ear = _ear;
    if (ear == null) return;
    // The recorder's chunks can end mid-sample and start at an odd offset,
    // so samples are read by hand and a split sample waits for its other byte.
    final data = _pending == null
        ? bytes
        : (BytesBuilder(copy: false)
                ..addByte(_pending!)
                ..add(bytes))
              .takeBytes();
    final count = data.length ~/ 2;
    _pending = data.length.isOdd ? data.last : null;
    final view = ByteData.sublistView(data);
    final samples = Float32List(count);
    for (var i = 0; i < count; i++) {
      samples[i] = view.getInt16(i * 2, Endian.little) / 32768.0;
    }
    _reportLevel(samples);
    ear.add(samples);
  }

  // Once a second the loudest sample is logged, so a silent microphone can be
  // told apart from speech that was not recognised.
  var _peak = 0.0;
  var _peakSamples = 0;

  void _reportLevel(Float32List samples) {
    for (final v in samples) {
      final a = v.abs();
      if (a > _peak) _peak = a;
    }
    _peakSamples += samples.length;
    if (_peakSamples >= _sampleRate) {
      log?.call('voice level peak=${_peak.toStringAsFixed(3)}');
      _peak = 0;
      _peakSamples = 0;
    }
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    await _mic?.cancel();
    _mic = null;
    _pending = null;
    await _speaking?.cancel();
    await _devices?.cancel();
    _ear?.close();
    _ear = null;
    if (await _recorder.isRecording()) await _recorder.stop();
    _reader?.close();
    _reader = null;
    _spotter?.close();
    _spotter = null;
    // The recorder holds a native recorder until it is disposed.
    await _recorder.dispose();
    await _commands.close();
    await _misses.close();
    log?.call('voice stopped');
  }

  /// sherpa-onnx reads models from files, so the bundled copies go to the
  /// app's support folder. Change the folder's name when a bundled model or
  /// the keyword file changes, or the old copy would stay in use.
  Future<String> _install(
    String assets,
    String folder,
    List<String> files,
  ) async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/$folder');
    await dir.create(recursive: true);
    for (final name in files) {
      final file = File('${dir.path}/$name');
      if (await file.exists()) continue;
      final data = await rootBundle.load('$assets/$name');
      // Renamed once whole: a copy cut short must not pass for the model.
      final part = File('${file.path}.part');
      await part.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      await part.rename(file.path);
    }
    return dir.path;
  }
}
