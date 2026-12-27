import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/voice/voice_command.dart';

/// Plays for the clip's own length unless stopped or interrupted first.
class FakePlayer implements ClipPlayer {
  final plays = <String>[];
  final speeds = <double>[];
  Completer<bool>? _current;
  Timer? _timer;

  /// The takes played back, in order; in [plays] each is [tryPlay].
  final recordings = <List<int>>[];
  static const tryPlay = 'try';

  /// How long a take lasts.
  static const tryLength = Duration(seconds: 2);

  @override
  Future<bool> play(Pack pack, Sentence sentence, {double speed = 1}) {
    plays.add(sentence.id);
    speeds.add(speed);
    return _run(
      Duration(milliseconds: (sentence.durationMs / speed).round()),
    );
  }

  @override
  Future<bool> playRecording(List<int> wav) {
    plays.add(tryPlay);
    recordings.add(wav);
    return _run(tryLength);
  }

  Future<bool> _run(Duration length) {
    final done = Completer<bool>();
    _current = done;
    _timer = Timer(length, () {
      if (!done.isCompleted) done.complete(true);
    });
    return done.future;
  }

  /// The system took playback away, as when earbuds are unplugged.
  void interrupt() {
    _timer?.cancel();
    final c = _current;
    if (c != null && !c.isCompleted) c.complete(false);
  }

  @override
  Future<void> stop() async => interrupt();
}

/// Each cue takes two seconds, like a short spoken phrase.
class FakeSpeaker implements CueSpeaker {
  final spoken = <String>[];

  /// The language asked for with each line of [spoken]; null is English.
  final languages = <String?>[];
  Completer<void>? _current;
  Timer? _timer;

  @override
  Future<void> speak(String text, {String? language}) {
    spoken.add(text);
    languages.add(language);
    final done = Completer<void>();
    _current = done;
    _timer = Timer(const Duration(seconds: 2), () {
      if (!done.isCompleted) done.complete();
    });
    return done.future;
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    final c = _current;
    if (c != null && !c.isCompleted) c.complete();
  }
}

class MemoryStore implements ProgressStore {
  MemoryStore({this.saveDelay = Duration.zero});

  /// How long a progress write takes.
  final Duration saveDelay;
  final indexes = <String, int>{};
  String? lastPack;

  @override
  Future<int?> loadIndex(String packId) async => indexes[packId];

  @override
  Future<void> saveIndex(String packId, int index) async {
    if (saveDelay > Duration.zero) await Future<void>.delayed(saveDelay);
    indexes[packId] = index;
  }

  @override
  Future<String?> loadLastPackId() async => lastPack;

  @override
  Future<void> saveLastPackId(String packId) async => lastPack = packId;
}

/// A pack as the app ships it, with its real clip lengths.
Pack bundledPack(String folder) {
  final base = 'assets/packs/$folder';
  return Pack.fromJson(
    jsonDecode(File('$base/manifest.json').readAsStringSync())
        as Map<String, dynamic>,
    PackLocation.asset(base),
  );
}

/// A three-sentence pack with the shape of the bundled sample.
Pack threeSentencePack() => Pack(
      id: 'three',
      title: 'Three',
      language: 'en',
      license: 'test',
      location: const PackLocation.directory('/packs/three'),
      sentences: [
        for (var i = 1; i <= 3; i++)
          Sentence(
            id: 's$i',
            text: 'Sentence number $i.',
            audio: 'clips/$i.wav',
            durationMs: 3000,
            words: const [],
          ),
      ],
    );

/// A listener that hears whatever a test says through [say].
class FakeListener implements CommandListener {
  FakeListener({this.failWith, this.startGate, this.notice});

  final String? failWith;

  /// Holds [start] back until completed, as loading the voice model does.
  final Completer<void>? startGate;
  final _commands = StreamController<VoiceCommand>.broadcast();
  final _misses = StreamController<bool>.broadcast();
  bool listening = false;
  int stops = 0;

  @override
  bool deaf = false;

  /// A deaf listener makes no command of what it hears.
  void say(VoiceCommand command) {
    if (!deaf) _commands.add(command);
  }

  /// Something said to the app that was not understood.
  void miss({bool hint = false}) => _misses.add(hint);

  @override
  Stream<VoiceCommand> get commands => _commands.stream;

  @override
  Stream<bool> get misses => _misses.stream;

  @override
  final String? notice;

  @override
  Future<void> start() async {
    await startGate?.future;
    if (failWith != null) throw StateError(failWith!);
    listening = true;
  }

  @override
  Future<void> stop() async {
    listening = false;
    stops++;
  }
}
