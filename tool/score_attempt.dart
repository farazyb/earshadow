// Scores two real recordings against one sentence through the real OpenRouter
// models, several times each, to see how far the marks spread and whether the
// pass mark separates a right attempt from a wrong one.
//
//   OPENROUTER_KEY=... dart run tool/score_attempt.dart [repeats] [model...]
//
// The right attempt is the sample pack's clip of the sentence; the wrong one
// is its clip of a different sentence. Needs ffmpeg on PATH. Makes
// 2 x repeats requests per model (default 3 repeats, the default model).
import 'dart:convert';
import 'dart:io';

import 'package:screenless_shadowing/scoring/openrouter_scorer.dart';
import 'package:screenless_shadowing/pack/pack.dart';

Future<List<int>> wavOf(String clip) async {
  final out = await Process.run(
    'ffmpeg',
    ['-v', 'error', '-i', clip, '-ac', '1', '-ar', '16000', '-f', 'wav', '-'],
    stdoutEncoding: null,
  );
  if (out.exitCode != 0) throw StateError('ffmpeg failed on $clip');
  return out.stdout as List<int>;
}

Future<void> main(List<String> args) async {
  final key = Platform.environment['OPENROUTER_KEY'] ?? '';
  if (key.isEmpty) {
    stderr.writeln('Set OPENROUTER_KEY.');
    exit(2);
  }
  const dir = 'assets/packs/gettysburg';
  final manifest =
      jsonDecode(File('$dir/manifest.json').readAsStringSync()) as Map;
  final first = (manifest['sentences'] as List).first as Map;
  final sentence = Sentence(
    id: first['id'] as String,
    text: first['text'] as String,
    audio: first['audio'] as String,
    durationMs: first['durationMs'] as int,
    words: const [],
  );
  final repeats = args.isEmpty ? 3 : int.parse(args.first);
  final models = args.length > 1
      ? args.sublist(1)
      : [OpenRouterScorer.defaultModel];
  final clips = {
    'right sentence': await wavOf('$dir/clips/001.mp3'),
    'wrong sentence': await wavOf('$dir/clips/003.mp3'),
  };
  for (final model in models) {
    final scorer = OpenRouterScorer(apiKey: key, model: model);
    for (final MapEntry(key: label, value: wav) in clips.entries) {
      final overall = <int>[];
      final words = <String?>[];
      for (var i = 0; i < repeats; i++) {
        final score = await scorer.score(sentence, wav);
        overall.add(score.overall);
        words.add(score.weakestWord);
      }
      overall.sort();
      stdout.writeln('$model, $label: overall $overall '
          '(range ${overall.first} to ${overall.last}), weakest words $words');
    }
  }
}
