import 'dart:async';

import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/pack/pack.dart';

/// Plays for the clip's own length unless stopped first.
class FakePlayer implements ClipPlayer {
  final plays = <String>[];
  Completer<void>? _current;
  Timer? _timer;

  @override
  Future<void> play(Pack pack, Sentence sentence) {
    plays.add(sentence.id);
    final done = Completer<void>();
    _current = done;
    _timer = Timer(Duration(milliseconds: sentence.durationMs), () {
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

/// Each cue takes two seconds, like a short spoken phrase.
class FakeSpeaker implements CueSpeaker {
  final spoken = <String>[];
  Completer<void>? _current;
  Timer? _timer;

  @override
  Future<void> speak(String text) {
    spoken.add(text);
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
  final indexes = <String, int>{};
  String? lastPack;

  @override
  Future<int?> loadIndex(String packId) async => indexes[packId];

  @override
  Future<void> saveIndex(String packId, int index) async =>
      indexes[packId] = index;

  @override
  Future<String?> loadLastPackId() async => lastPack;

  @override
  Future<void> saveLastPackId(String packId) async => lastPack = packId;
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
