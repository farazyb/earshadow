import 'dart:io';

import 'package:screenless_shadowing/pack/my_sentences.dart';

/// Stands in for the phone's speech engine: writes a clip file and reports a
/// length by the number of words.
class FakeVoice implements ClipVoice {
  /// The sentence the engine fails on, as an engine error would.
  String? failsOn;

  @override
  Future<Duration> make(String text, String path) async {
    // A failing engine can leave a partly written file behind.
    await File(path).writeAsBytes(const [82, 73, 70, 70]);
    if (text == failsOn) throw StateError('Error from TextToSpeech (synth)');
    return Duration(milliseconds: 200 * wordCount(text) + 400);
  }
}
