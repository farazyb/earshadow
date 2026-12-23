import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../engine/ports.dart';
import '../voice/voice_command.dart';
import 'utterance_gate.dart';

const _modelAssets = [
  'encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx',
  'decoder-epoch-12-avg-2-chunk-16-left-64.onnx',
  'joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx',
  'tokens.txt',
  'keywords.txt',
];

/// The keyword model takes 16 kHz mono.
const _sampleRate = 16000;

/// Hears the wake word and a command on the microphone with sherpa-onnx's keyword
/// spotter, entirely on the phone. The spotter matches the wake word and the
/// command as one phrase, so a command word inside a sentence does nothing.
class SherpaCommandListener implements CommandListener {
  SherpaCommandListener({this.log, AudioRecorder? recorder})
      : _recorder = recorder ?? AudioRecorder();

  final void Function(String)? log;
  final AudioRecorder _recorder;
  final _commands = StreamController<VoiceCommand>.broadcast();

  sherpa.KeywordSpotter? _spotter;
  sherpa.OnlineStream? _stream;
  StreamSubscription<Uint8List>? _mic;
  int? _pending;

  @override
  Stream<VoiceCommand> get commands => _commands.stream;

  /// Asks for the microphone permission. It must be settled before the
  /// session's foreground service starts: the service declares the microphone
  /// type, and Android refuses to start such a service without the permission.
  Future<bool> askPermission() => _recorder.hasPermission();

  @override
  Future<void> start() async {
    if (_mic != null) return;
    if (!await _recorder.hasPermission()) {
      throw StateError('Microphone permission was refused');
    }
    final dir = await _installModel();
    sherpa.initBindings();
    _spotter = sherpa.KeywordSpotter(
      sherpa.KeywordSpotterConfig(
        model: sherpa.OnlineModelConfig(
          transducer: sherpa.OnlineTransducerModelConfig(
            encoder: '$dir/${_modelAssets[0]}',
            decoder: '$dir/${_modelAssets[1]}',
            joiner: '$dir/${_modelAssets[2]}',
          ),
          tokens: '$dir/${_modelAssets[3]}',
          numThreads: 1,
          debug: false,
        ),
        keywordsFile: '$dir/${_modelAssets[4]}',
      ),
    );
    _stream = _spotter!.createStream();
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
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceRecognition,
          manageBluetooth: false,
        ),
      ),
    );
    _mic = audio.listen(_onAudio);
    log?.call('voice listening');
  }

  void _onAudio(Uint8List bytes) {
    final spotter = _spotter;
    final stream = _stream;
    if (spotter == null || stream == null) return;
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
    _gate.add(samples);
    _resetAfterSilence(samples);
    // The silence check above may have replaced the stream.
    final live = _stream!;
    live.acceptWaveform(samples: samples, sampleRate: _sampleRate);
    while (spotter.isReady(live)) {
      spotter.decode(live);
      final keyword = spotter.getResult(live).keyword;
      if (keyword.isEmpty) continue;
      // The spotter keeps matching the same words until it starts over.
      _freshStream();
      if (!_gate.allows(keyword)) {
        log?.call('voice ignored $keyword inside a sentence');
        break;
      }
      final command = VoiceCommand.fromKeywordName(keyword);
      log?.call('voice heard $keyword');
      if (command != null && !_commands.isClosed) _commands.add(command);
      break;
    }
  }

  // The keyword spotter stops matching reliably once one stream has carried
  // minutes of speech: recorded phrases it catches in a fresh stream went
  // unheard after several minutes of earlier talk. A pause in the talk is the
  // safe place to start a fresh stream, because no phrase is cut in half there.
  // Quiet is judged over 100 ms windows: the microphone's chunks can be as
  // short as 10 ms, and a chunk inside a word can be quieter than the limit.
  static const _quietPeak = 0.03;
  static const _windowSamples = _sampleRate ~/ 10;
  static const _quietWindows = 10;
  var _windowPeak = 0.0;
  var _windowFill = 0;
  var _quiet = 0;
  var _heardSpeech = false;
  final _gate = UtteranceGate();

  // A new stream, not OnlineStream reset: after a reset the same spotter
  // missed phrases that a new stream catches, in recorded speech replayed
  // offline with the same keywords.
  void _freshStream() {
    _stream!.free();
    _stream = _spotter!.createStream();
  }

  void _resetAfterSilence(Float32List samples) {
    for (final v in samples) {
      final a = v.abs();
      if (a > _windowPeak) _windowPeak = a;
    }
    _windowFill += samples.length;
    if (_windowFill < _windowSamples) return;
    final quietWindow = _windowPeak < _quietPeak;
    _windowPeak = 0;
    _windowFill = 0;
    if (!quietWindow) {
      _quiet = 0;
      _heardSpeech = true;
      return;
    }
    _quiet++;
    if (_heardSpeech && _quiet >= _quietWindows) {
      _freshStream();
      _heardSpeech = false;
    }
  }

  // Once a second the loudest sample is logged, so a silent microphone can be
  // told apart from speech the spotter did not recognise.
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
    await _mic?.cancel();
    _mic = null;
    _pending = null;
    if (await _recorder.isRecording()) await _recorder.stop();
    _stream?.free();
    _stream = null;
    _spotter?.free();
    _spotter = null;
    log?.call('voice stopped');
  }

  /// sherpa-onnx reads models from files, so the bundled copies go to the
  /// app's support folder. Change the folder's number when the bundled model
  /// or keyword file changes, or the old copy would stay in use.
  Future<String> _installModel() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/voice-model-5');
    await dir.create(recursive: true);
    for (final name in _modelAssets) {
      final file = File('${dir.path}/$name');
      if (await file.exists()) continue;
      final data = await rootBundle.load('assets/voice/$name');
      await file.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    }
    return dir.path;
  }
}
