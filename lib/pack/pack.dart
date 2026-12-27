/// Sentence-pack format "screenless-shadowing-pack/1".
///
/// A pack is a folder holding `manifest.json` and the audio clips it names,
/// each path relative to the folder. See docs/pack-format.md.
library;

const packFormat = 'screenless-shadowing-pack/1';

class Word {
  const Word({required this.text, required this.startMs, required this.endMs});

  final String text;
  final int startMs;
  final int endMs;
}

class Sentence {
  const Sentence({
    required this.id,
    required this.text,
    required this.audio,
    required this.durationMs,
    required this.words,
  });

  final String id;
  final String text;

  /// Clip path relative to the pack folder.
  final String audio;
  final int durationMs;
  final List<Word> words;
}

/// Where a pack's files live: inside the app's assets or in a device folder.
class PackLocation {
  const PackLocation.asset(this.base) : isAsset = true;
  const PackLocation.directory(this.base) : isAsset = false;

  final bool isAsset;

  /// Asset key prefix or directory path, without a trailing slash.
  final String base;

  String resolve(String relative) => '$base/$relative';
}

class Pack {
  const Pack({
    required this.id,
    required this.title,
    required this.language,
    required this.license,
    required this.sentences,
    required this.location,
  });

  final String id;
  final String title;
  final String language;
  final String license;
  final List<Sentence> sentences;
  final PackLocation location;

  String clipPath(Sentence s) => location.resolve(s.audio);

  /// Throws [FormatException] naming the offending field when the manifest
  /// does not follow the format.
  factory Pack.fromJson(Map<String, dynamic> json, PackLocation location) {
    final format = json['format'];
    if (format != packFormat) {
      throw FormatException('Unsupported pack format: $format');
    }
    final raw = json['sentences'];
    if (raw is! List || raw.isEmpty) {
      throw const FormatException('Pack has no sentences');
    }
    final seen = <String>{};
    final sentences = <Sentence>[];
    for (var i = 0; i < raw.length; i++) {
      final s = _sentence(raw[i], i);
      if (!seen.add(s.id)) {
        throw FormatException('Duplicate sentence id ${s.id}');
      }
      sentences.add(s);
    }
    return Pack(
      id: _string(json, 'id', 'pack'),
      title: _string(json, 'title', 'pack'),
      language: _string(json, 'language', 'pack'),
      license: _string(json, 'license', 'pack'),
      sentences: List.unmodifiable(sentences),
      location: location,
    );
  }
}

/// One sentence to practise and the pack it comes from.
class PracticeItem {
  const PracticeItem(this.pack, this.sentence);

  final Pack pack;
  final Sentence sentence;

  /// Sentence ids repeat between packs, so neither half is enough alone.
  String get key => '${pack.id}/${sentence.id}';
}

String _string(Map<dynamic, dynamic> m, String key, String where) {
  final v = m[key];
  if (v is! String || v.trim().isEmpty) {
    throw FormatException('$where: "$key" must be a non-empty string');
  }
  return v;
}

int _int(Map<dynamic, dynamic> m, String key, String where) {
  final v = m[key];
  if (v is! int || v < 0) {
    throw FormatException('$where: "$key" must be a non-negative integer');
  }
  return v;
}

Sentence _sentence(dynamic raw, int index) {
  final where = 'sentences[$index]';
  if (raw is! Map) throw FormatException('$where must be an object');
  final audio = _string(raw, 'audio', where);
  if (audio.startsWith('/') || audio.split('/').contains('..')) {
    throw FormatException('$where: "audio" must stay inside the pack folder');
  }
  final durationMs = _int(raw, 'durationMs', where);
  final rawWords = raw['words'];
  if (rawWords is! List) {
    throw FormatException('$where: "words" must be a list');
  }
  final words = <Word>[];
  var previousEnd = 0;
  for (var k = 0; k < rawWords.length; k++) {
    final w = rawWords[k];
    final ww = '$where.words[$k]';
    if (w is! Map) throw FormatException('$ww must be an object');
    final word = Word(
      text: _string(w, 'text', ww),
      startMs: _int(w, 'startMs', ww),
      endMs: _int(w, 'endMs', ww),
    );
    if (word.endMs < word.startMs ||
        word.startMs < previousEnd ||
        word.endMs > durationMs) {
      throw FormatException('$ww: timings must be ordered inside the clip');
    }
    previousEnd = word.endMs;
    words.add(word);
  }
  return Sentence(
    id: _string(raw, 'id', where),
    text: _string(raw, 'text', where),
    audio: audio,
    durationMs: durationMs,
    words: List.unmodifiable(words),
  );
}
