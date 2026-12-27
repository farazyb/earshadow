import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../voice/command_ear.dart';

/// The keyword spotter's files, in assets/voice/.
const spotterFiles = [
  'encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx',
  'decoder-epoch-12-avg-2-chunk-16-left-64.onnx',
  'joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx',
  'tokens.txt',
  'keywords.txt',
];

/// sherpa-onnx's keyword spotter, which matches the wake word and the command
/// as one phrase, so a command word inside a sentence does nothing.
class SherpaPhraseSpotter implements PhraseSpotter {
  /// [dir] holds [spotterFiles]; sherpa's bindings must be initialised.
  SherpaPhraseSpotter(String dir)
    : _spotter = sherpa.KeywordSpotter(
        sherpa.KeywordSpotterConfig(
          model: sherpa.OnlineModelConfig(
            transducer: sherpa.OnlineTransducerModelConfig(
              encoder: '$dir/${spotterFiles[0]}',
              decoder: '$dir/${spotterFiles[1]}',
              joiner: '$dir/${spotterFiles[2]}',
            ),
            tokens: '$dir/${spotterFiles[3]}',
            numThreads: 1,
            debug: false,
          ),
          keywordsFile: '$dir/${spotterFiles[4]}',
        ),
      ) {
    _stream = _spotter.createStream();
  }

  final sherpa.KeywordSpotter _spotter;
  late sherpa.OnlineStream _stream;

  @override
  String? accept(Float32List samples) {
    _stream.acceptWaveform(samples: samples, sampleRate: 16000);
    while (_spotter.isReady(_stream)) {
      _spotter.decode(_stream);
      final keyword = _spotter.getResult(_stream).keyword;
      if (keyword.isEmpty) continue;
      // The spotter keeps matching the same words until it starts over.
      restart();
      return keyword;
    }
    return null;
  }

  // A new stream, not OnlineStream reset: after a reset the same spotter
  // missed phrases that a new stream catches, in recorded speech replayed
  // offline with the same keywords.
  @override
  void restart() {
    _stream.free();
    _stream = _spotter.createStream();
  }

  @override
  void close() {
    _stream.free();
    _spotter.free();
  }
}
