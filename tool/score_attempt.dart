// Scores two real recordings against one sentence through the real OpenRouter
// model, to see the scorer separate a right attempt from a wrong one.
//
//   OPENROUTER_KEY=... dart run tool/score_attempt.dart [model]
//
// The right attempt is the sample pack's clip of the sentence; the wrong one
// is its clip of a different sentence. Needs ffmpeg on PATH. Two requests.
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
  final scorer = OpenRouterScorer(
    apiKey: key,
    model: args.isEmpty ? OpenRouterScorer.defaultModel : args.first,
  );
  for (final (label, clip) in [
    ('right sentence', '$dir/clips/001.mp3'),
    ('wrong sentence', '$dir/clips/003.mp3'),
  ]) {
    final score = await scorer.score(sentence, await wavOf(clip));
    stdout.writeln('$label: overall ${score.overall} '
        '(vocabulary ${score.vocabulary}, pronunciation ${score.pronunciation}, '
        'fluency ${score.fluency})');
  }
}
