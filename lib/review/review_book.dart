import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/ports.dart';
import '../meaning/saved_meanings.dart';
import '../pack/pack.dart';
import 'history.dart';
import 'schedule.dart';

/// The review schedule of every practised sentence, saved per pack, and the
/// way into the history.
///
/// Changes show at once and are written behind, so a session reads its own
/// passes without waiting for the disk.
class ReviewBook implements PracticeLog {
  ReviewBook(this._prefs, {required this.mastery, this.history, this.log});

  final SharedPreferences _prefs;

  /// The passes and skips kept by the mastery gate. A pass of any kind is
  /// recorded here too, so every screen counts the same sentences as passed.
  final MasteryStore mastery;

  /// Null where tries are only read about, not made.
  final PracticeHistory? history;
  final void Function(String)? log;

  final _packs = <String, Map<String, ReviewEntry>>{};

  static String _key(String packId) => 'review.$packId';

  int get _today => dayOf(clock.now());

  /// Reads the schedule of [packs], and schedules sentences that were passed
  /// or skipped before there was one.
  Future<void> load(List<Pack> packs) async {
    final today = _today;
    var seeded = 0;
    for (final pack in packs) {
      final saved = _prefs.getString(_key(pack.id));
      final entries = <String, ReviewEntry>{
        if (saved != null)
          for (final e in (jsonDecode(saved) as Map<String, dynamic>).entries)
            e.key: ReviewEntry.fromJson(e.value as List<dynamic>),
      };
      _packs[pack.id] = entries;
      final marks = await mastery.load(pack.id);
      var added = false;
      for (final sentence in pack.sentences) {
        final mark = marks[sentence.id];
        if (mark == null || entries.containsKey(sentence.id)) continue;
        entries[sentence.id] = mark == Mastery.mastered
            ? ReviewEntry.passedEarlier(today, seeded++)
            : ReviewEntry.open(today);
        added = true;
      }
      if (added) await _save(pack.id);
    }
  }

  ReviewEntry? entry(PracticeItem item) =>
      _packs[item.pack.id]?[item.sentence.id];

  ReadySentences ready(List<Pack> packs) =>
      readySentences(packs, entry, _today);

  @override
  bool isNew(PracticeItem item) => entry(item) == null;

  @override
  Future<void> tried(
    PracticeItem item, {
    required Duration took,
    AttemptScore? marks,
    String? unclearWord,
  }) async {
    final today = _today;
    final saved = _set(item, (e) => marks == null ? e : e.tried(today));
    try {
      await history?.add(
        TryRecord(
          time: clock.now(),
          packId: item.pack.id,
          sentenceId: item.sentence.id,
          seconds: (took.inMilliseconds / 100).round() / 10,
          vocabulary: marks?.vocabulary,
          pronunciation: marks?.pronunciation,
          fluency: marks?.fluency,
          unclearWord: unclearWord,
        ),
      );
    } on Object catch (e) {
      // A full disk must not end a session.
      log?.call('history write failed: ${e.runtimeType}');
    }
    await saved;
  }

  @override
  Future<void> passed(PracticeItem item) async {
    final today = _today;
    final saved = _set(item, (e) => e.passed(today));
    await mastery.save(item.pack.id, item.sentence.id, Mastery.mastered);
    await saved;
  }

  @override
  Future<void> skipped(PracticeItem item) {
    final today = _today;
    return _set(item, (e) => e.skipped(today));
  }

  @override
  bool backTomorrow(PracticeItem item) {
    final e = entry(item);
    return e != null && !e.done && e.due == _today + 1;
  }

  /// Drops everything kept about a pack that was removed.
  Future<void> forget(String packId) async {
    _packs.remove(packId);
    await _prefs.remove(_key(packId));
    await SavedMeanings.forget(_prefs, packId);
    await history?.forget(packId);
  }

  Future<void> _set(
    PracticeItem item,
    ReviewEntry Function(ReviewEntry) change,
  ) {
    final entries = _packs.putIfAbsent(item.pack.id, () => {});
    final id = item.sentence.id;
    entries[id] = change(entries[id] ?? ReviewEntry.open(_today));
    return _save(item.pack.id);
  }

  Future<void> _save(String packId) => _prefs.setString(
    _key(packId),
    jsonEncode({
      for (final e in _packs[packId]!.entries) e.key: e.value.toJson(),
    }),
  );
}
