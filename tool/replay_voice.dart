/// Replays recordings through the app's own listener and counts what it does.
///
///     python tool/make_replay_set.py <recordings> <set-dir>
///     dart run tool/replay_voice.dart <set-dir> [--spotter-only] [--only=<group>]
///
/// The recordings are fed as the microphone feeds them, 100 ms at a time,
/// through the keyword spotter in assets/voice/, the second recogniser in
/// assets/second_listener/ and CommandEar. --spotter-only leaves the second
/// recogniser out, for comparison. --only= replays one group and prints what
/// the listener made of each recording it missed. Run it from the repository
/// root.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:screenless_shadowing/audio/phrase_spotter.dart';
import 'package:screenless_shadowing/audio/speech_reader.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/voice/command_ear.dart';
import 'package:screenless_shadowing/voice/voice_command.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

class _Session implements SessionView {
  _Session(this.sentence);

  @override
  String sentence;

  @override
  bool get paused => false;

  @override
  int get actions => 0;
}

/// The folder of the sherpa libraries this package was resolved with.
Future<String> _libraries() async {
  final uri = await Isolate.resolvePackageUri(
    Uri.parse('package:sherpa_onnx_linux/sherpa_onnx_linux.dart'),
  );
  if (uri != null) {
    final dir = Directory.fromUri(uri.resolve('../linux/x64'));
    if (dir.existsSync()) return dir.path;
  }
  throw StateError('no sherpa libraries: this tool runs on Linux x64');
}

Float32List _wav(String path) {
  final bytes = File(path).readAsBytesSync();
  final pcm = ByteData.sublistView(bytes, 44);
  return Float32List.fromList([
    for (var i = 0; i + 1 < pcm.lengthInBytes; i += 2)
      pcm.getInt16(i, Endian.little) / 32768,
  ]);
}

Future<void> main(List<String> args) async {
  final set = args.first;
  final library = await _libraries();
  sherpa.initBindings(library);
  final spotter = SherpaPhraseSpotter('assets/voice');
  final reader = args.contains('--spotter-only')
      ? null
      : await MoonshineReader.start(
          'assets/second_listener',
          libraryPath: library,
        );

  final counts = <String, Map<String, int>>{};
  final wrong = <String>[];
  final items = (jsonDecode(File('$set/index.json').readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();
  final only = [
    for (final a in args)
      if (a.startsWith('--only=')) a.substring(7),
  ];
  if (only.isNotEmpty) items.removeWhere((i) => !only.contains(i['group']));
  for (final item in items) {
    final want = item['command'] as String?;
    final heard = <VoiceCommand>[];
    var misses = 0;
    final traces = <String>[];
    final ear = CommandEar(
      spotter: spotter,
      reader: reader,
      session: _Session(item['sentence'] as String? ?? ''),
      onCommand: heard.add,
      onMiss: (_) => misses++,
      trace: traces.add,
    );
    spotter.restart();
    final samples = _wav('$set/${item['file']}');
    for (var at = 0; at + 1600 <= samples.length; at += 1600) {
      ear.add(Float32List.sublistView(samples, at, at + 1600));
      await ear.idle;
    }
    ear.close();

    final names = heard.map((c) => c.keywordName.substring(6)).toList();
    final String outcome;
    if (want == null) {
      outcome = names.isNotEmpty
          ? 'FALSE command'
          : misses > 0
          ? 'FALSE say again'
          : 'quiet';
    } else if (names.any((n) => n != want)) {
      outcome = 'WRONG';
    } else if (names.isNotEmpty) {
      outcome = 'right';
    } else {
      outcome = misses > 0 ? 'asks again' : 'silent';
    }
    final group = counts.putIfAbsent(item['group'] as String, () => {});
    group[outcome] = (group[outcome] ?? 0) + 1;
    final missed = only.isNotEmpty && outcome != 'right' && outcome != 'quiet';
    if (missed || outcome == 'WRONG' || outcome.startsWith('FALSE')) {
      wrong.add('${item['file']}: $names ${traces.join(' | ')}');
    }
  }
  reader?.close();
  spotter.close();

  for (final entry in counts.entries) {
    final total = entry.value.values.fold(0, (a, b) => a + b);
    final parts = [
      for (final o in entry.value.entries) '${o.key} ${o.value}',
    ]..sort();
    stdout.writeln('${entry.key} (of $total): ${parts.join(', ')}');
  }
  wrong.forEach(stdout.writeln);
}
