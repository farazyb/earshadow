/// The practice history: one record per try, kept in the app's private
/// storage. No sound and no key are ever part of it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class TryRecord {
  const TryRecord({
    required this.time,
    required this.packId,
    required this.sentenceId,
    required this.seconds,
    this.vocabulary,
    this.pronunciation,
    this.fluency,
    this.unclearWord,
  });

  final DateTime time;
  final String packId;
  final String sentenceId;

  /// Practice time of this try, pauses left out.
  final double seconds;

  /// The three marks, all null for a try that was not marked.
  final int? vocabulary;
  final int? pronunciation;
  final int? fluency;

  /// The word a missed try was told was unclear.
  final String? unclearWord;

  Map<String, Object?> toJson() => {
    'time': time.toUtc().toIso8601String(),
    'pack': packId,
    'sentence': sentenceId,
    'seconds': seconds,
    if (vocabulary != null) 'vocabulary': vocabulary,
    if (pronunciation != null) 'pronunciation': pronunciation,
    if (fluency != null) 'fluency': fluency,
    if (unclearWord != null) 'unclear': unclearWord,
  };

  factory TryRecord.fromJson(Map<String, dynamic> json) => TryRecord(
    time: DateTime.parse(json['time'] as String).toLocal(),
    packId: json['pack'] as String,
    sentenceId: json['sentence'] as String,
    seconds: (json['seconds'] as num).toDouble(),
    vocabulary: json['vocabulary'] as int?,
    pronunciation: json['pronunciation'] as int?,
    fluency: json['fluency'] as int?,
    unclearWord: json['unclear'] as String?,
  );
}

abstract class PracticeHistory {
  Future<void> add(TryRecord record);

  /// Every try, oldest first.
  Future<List<TryRecord>> load();

  /// Drops the tries of a pack that was removed.
  Future<void> forget(String packId);
}

/// One JSON object per line, so a try is added without rewriting the rest and
/// a line cut off by a killed process costs only itself.
class FileHistory implements PracticeHistory {
  FileHistory(this.file);

  /// The history of this install, in storage no other app can read.
  static Future<FileHistory> open() async {
    final dir = await getApplicationSupportDirectory();
    return FileHistory(File('${dir.path}/history.jsonl'));
  }

  final File file;

  /// Writes queue here: two appends at once could interleave their bytes.
  Future<void> _last = Future.value();

  Future<void> _queue(Future<void> Function() write) {
    final done = _last.then((_) => write());
    // A failed write is the caller's to hear of, and must not stop the queue.
    _last = done.then((_) {}, onError: (_) {});
    return done;
  }

  @override
  Future<void> add(TryRecord record) => _queue(() async {
    // Starting on a new line keeps a cut-off last line from swallowing this
    // record; the empty line that usually results is skipped on reading.
    await file.writeAsString(
      '\n${jsonEncode(record.toJson())}',
      mode: FileMode.append,
      flush: true,
    );
  });

  @override
  Future<List<TryRecord>> load() async {
    await _last;
    if (!await file.exists()) return [];
    final records = <TryRecord>[];
    for (final line in await file.readAsLines()) {
      try {
        records.add(
          TryRecord.fromJson(jsonDecode(line) as Map<String, dynamic>),
        );
      } on Object {
        continue;
      }
    }
    return records;
  }

  @override
  Future<void> forget(String packId) async {
    final kept = [
      for (final r in await load())
        if (r.packId != packId) '\n${jsonEncode(r.toJson())}',
    ];
    await _queue(() async {
      await file.writeAsString(kept.join(), flush: true);
    });
  }
}
