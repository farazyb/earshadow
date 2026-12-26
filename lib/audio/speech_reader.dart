import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../voice/command_ear.dart';

/// The second recogniser's files, in assets/second_listener/.
const readerFiles = [
  'preprocess.onnx',
  'encode.int8.onnx',
  'uncached_decode.int8.onnx',
  'cached_decode.int8.onnx',
  'tokens.txt',
];

/// Moonshine English through sherpa-onnx, in an isolate of its own: a reading
/// takes long enough to stall the screen and the keyword spotter.
class MoonshineReader implements SpeechReader {
  MoonshineReader._(this._worker, this._replies);

  final SendPort _worker;
  final ReceivePort _replies;
  final _waiting = <Completer<String>>[];

  /// [dir] holds [readerFiles]. [libraryPath] points at the sherpa libraries
  /// outside an app, as in tool/replay_voice.dart.
  static Future<MoonshineReader> start(
    String dir, {
    String? libraryPath,
  }) async {
    final replies = ReceivePort();
    final ready = Completer<SendPort>();
    MoonshineReader? reader;
    replies.listen((message) {
      if (message is SendPort) {
        ready.complete(message);
      } else if (!ready.isCompleted) {
        ready.completeError(StateError('$message'));
      } else {
        // Replies come in the order the stretches were sent.
        reader!._waiting.removeAt(0).complete(message as String);
      }
    });
    await Isolate.spawn(_work, (replies.sendPort, dir, libraryPath));
    try {
      return reader = MoonshineReader._(await ready.future, replies);
    } on Object {
      replies.close();
      rethrow;
    }
  }

  @override
  Future<String> read(Float32List samples) {
    final done = Completer<String>();
    _waiting.add(done);
    _worker.send(samples);
    return done.future;
  }

  @override
  void close() {
    _worker.send(null);
    for (final done in _waiting) {
      done.complete('');
    }
    _waiting.clear();
    _replies.close();
  }
}

Future<void> _work((SendPort, String, String?) setup) async {
  final (replies, dir, libraryPath) = setup;
  final sherpa.OfflineRecognizer recognizer;
  try {
    sherpa.initBindings(libraryPath);
    recognizer = sherpa.OfflineRecognizer(
      sherpa.OfflineRecognizerConfig(
        model: sherpa.OfflineModelConfig(
          moonshine: sherpa.OfflineMoonshineModelConfig(
            preprocessor: '$dir/${readerFiles[0]}',
            encoder: '$dir/${readerFiles[1]}',
            uncachedDecoder: '$dir/${readerFiles[2]}',
            cachedDecoder: '$dir/${readerFiles[3]}',
          ),
          tokens: '$dir/${readerFiles[4]}',
          numThreads: 1,
          debug: false,
        ),
      ),
    );
  } on Object catch (e) {
    replies.send('$e');
    return;
  }
  final requests = ReceivePort();
  replies.send(requests.sendPort);
  await for (final samples in requests) {
    if (samples == null) break;
    var text = '';
    try {
      final stream = recognizer.createStream();
      stream.acceptWaveform(
        samples: samples as Float32List,
        sampleRate: 16000,
      );
      recognizer.decode(stream);
      text = recognizer.getResult(stream).text.trim();
      stream.free();
    } on Object {
      // An unreadable stretch counts as silence.
    }
    replies.send(text);
  }
  requests.close();
  recognizer.free();
}
