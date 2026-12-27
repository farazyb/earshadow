/// Packs made on the phone from sentences the owner typed or shared.
library;

import 'dart:convert';
import 'dart:io';

import '../service/service_controller.dart';
import 'pack.dart';

/// A sentence with more words than this is marked as long: more than a learner
/// easily holds and repeats in one go.
const longSentenceWords = 12;

int wordCount(String sentence) => RegExp(r'\S+').allMatches(sentence).length;

/// The sentences of the text field: one per line, blank lines left out.
List<String> sentenceLines(String text) => [
      for (final line in const LineSplitter().convert(text))
        if (line.trim().isNotEmpty) line.trim(),
    ];

/// What to open "Add my sentences" with for text shared from another app, or
/// null when the share is not for it: a YouTube link goes to the server.
List<String>? sharedSentences(String text) {
  if (ServiceController.youtubeLinkIn(text) != null) return null;
  final sentences = splitSentences(text);
  return sentences.isEmpty ? null : sentences;
}

final _link = RegExp(r'https?://\S+');
final _listMarker = RegExp(r'^\s*([-*•·]|\d{1,2}[.)])\s+');
final _lineEnd = RegExp(r'''[.!?…。！？]["'”’)\]]*$''');
final _sentenceEnd = RegExp(r'''[.!?…]+["'”’)\]]*\s+|[。！？]["'”’」』）]*\s*''');
final _startsLower = RegExp(r'^\p{Ll}', unicode: true);
// A full stop after these ends a word, not a sentence.
final _abbreviation = RegExp(
  r'(^|[\s(])(Mr|Mrs|Ms|Dr|Prof|St|Sr|Jr|vs|e\.g|i\.e|[A-HJ-Z])\.$',
);

/// Cuts running text into sentences. A line break ends one too, unless the
/// next line goes on in lower case, as text copied from a page or a PDF does.
/// Links are dropped: a voice would spell them out.
List<String> splitSentences(String text) {
  var body = text.replaceAll(_link, ' ').trim();
  // Browsers share a selection wrapped in quotes, with the page's link.
  if (body.length > 1 && '"“'.contains(body[0])) {
    final inner = body.substring(1, body.length - 1);
    if ('"”'.contains(body[body.length - 1]) &&
        !inner.contains(RegExp('["“”]'))) {
      body = inner;
    }
  }
  final paragraphs = <String>[];
  var open = false;
  for (final raw in const LineSplitter().convert(body)) {
    final line = raw.replaceFirst(_listMarker, '').trim();
    if (line.isEmpty) {
      open = false;
    } else if (open && _startsLower.hasMatch(line)) {
      paragraphs.last = '${paragraphs.last} $line';
      open = !_lineEnd.hasMatch(line);
    } else {
      paragraphs.add(line);
      open = !_lineEnd.hasMatch(line);
    }
  }
  final sentences = <String>[];
  for (final paragraph in paragraphs) {
    var start = 0;
    void cut(int end) {
      final sentence =
          paragraph.substring(start, end).replaceAll(RegExp(r'\s+'), ' ').trim();
      // Rules and stray punctuation have nothing to say.
      if (sentence.contains(RegExp(r'[\p{L}\p{N}]', unicode: true))) {
        sentences.add(sentence);
      }
      start = end;
    }

    for (final end in _sentenceEnd.allMatches(paragraph)) {
      if (_startsLower.hasMatch(paragraph.substring(end.end))) continue;
      final before = paragraph.substring(start, end.start + 1);
      if (_abbreviation.hasMatch(before)) continue;
      cut(end.end);
    }
    cut(paragraph.length);
  }
  return sentences;
}

/// The phone's own voice, writing a sentence to a sound file.
abstract class ClipVoice {
  /// Writes [text] as audio to [path] and returns the clip's length. Throws
  /// when the voice cannot.
  Future<Duration> make(String text, String path);
}

/// A pack could not be saved; [message] is one sentence for the owner.
class SaveFailed implements Exception {
  const SaveFailed(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Makes and removes the packs that live on the phone.
class PhonePacks {
  PhonePacks({
    required this.root,
    required this.voice,
    this.now = DateTime.now,
  });

  /// The folder the app finds packs in.
  final Future<Directory> Function() root;
  final ClipVoice voice;
  final DateTime Function() now;

  Future<void> _tail = Future.value();

  /// Saves [sentences] as a pack named [name]; [onClip] hears how many clips
  /// are made. Either the whole pack appears or nothing does.
  Future<Pack> save(
    String name,
    List<String> sentences, {
    void Function(int made)? onClip,
  }) {
    // One at a time: each save clears what an interrupted one left behind.
    final turn = _tail.then((_) => _save(name, sentences, onClip));
    _tail = turn.then((_) {}, onError: (Object _) {});
    return turn;
  }

  Future<Pack> _save(
    String name,
    List<String> sentences,
    void Function(int)? onClip,
  ) async {
    const unwritten = SaveFailed(
      'The phone could not store the pack, so nothing was saved.',
    );
    final id = 'mine-${now().millisecondsSinceEpoch}';
    Directory? work;
    try {
      final packs = await root();
      // Beside the packs folder, not in it, so that a pack half made is never
      // listed, and on the same storage, so that moving it in is one step.
      final staging = Directory('${packs.parent.path}/pack-staging');
      if (await staging.exists()) await staging.delete(recursive: true);
      work = Directory('${staging.path}/$id');
      await Directory('${work.path}/clips').create(recursive: true);

      final entries = <Map<String, Object>>[];
      for (var i = 0; i < sentences.length; i++) {
        final number = '${i + 1}'.padLeft(3, '0');
        final clip = 'clips/$number.wav';
        final Duration length;
        try {
          length = await voice.make(sentences[i], '${work.path}/$clip');
        } on Object {
          throw SaveFailed(
            "The phone's voice could not read sentence ${i + 1}, "
            'so nothing was saved.',
          );
        }
        entries.add({
          'id': 's$number',
          'text': sentences[i],
          'audio': clip,
          'durationMs': length.inMilliseconds,
          'words': const <Object>[],
        });
        onClip?.call(i + 1);
      }

      final manifest = {
        'format': packFormat,
        'id': id,
        'title': name.trim(),
        'language': 'en',
        'license': "Your own sentences, read by this phone's voice.",
        'sentences': entries,
      };
      final target = '${packs.path}/$id';
      // Read back by the app's own rules before the pack is let in.
      final pack = Pack.fromJson(manifest, PackLocation.directory(target));
      await File('${work.path}/manifest.json')
          .writeAsString(jsonEncode(manifest));
      await work.rename(target);
      return pack;
    } on FileSystemException {
      throw unwritten;
    } finally {
      // Gone already when the pack was moved into place.
      if (work != null && await work.exists()) {
        await work.delete(recursive: true);
      }
    }
  }

  /// Deletes a pack the owner added. A bundled one is part of the app.
  Future<void> remove(Pack pack) async {
    if (pack.location.isAsset) {
      throw StateError('A bundled pack cannot be removed');
    }
    await Directory(pack.location.base).delete(recursive: true);
  }
}
