/// Spaced review: when a sentence comes back. See docs/review.md.
library;

import '../pack/pack.dart';

/// Days a passed sentence waits, one step further after each good pass.
const reviewWaits = [1, 3, 7, 21];

/// Days sentences passed before there was a schedule are spread over.
const _seedDays = 7;

/// A local calendar day as a number, so that a clock change or a late session
/// cannot shorten or stretch a wait.
int dayOf(DateTime time) =>
    DateTime.utc(time.year, time.month, time.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

/// Where one practised sentence stands. A sentence with no entry is new.
class ReviewEntry {
  const ReviewEntry({
    required this.step,
    required this.due,
    this.done = false,
    this.tries = 0,
    this.triedOn = 0,
  });

  /// Practised today and not passed yet.
  const ReviewEntry.open(int today) : this(step: 0, due: today);

  /// Passed before there was a schedule; [order] spreads these over the week.
  const ReviewEntry.passedEarlier(int today, int order)
    : this(step: 1, due: today + 1 + order % _seedDays);

  /// 0 until the first pass, then the place in [reviewWaits] counted from 1.
  final int step;

  /// The [dayOf] day it comes back.
  final int due;

  /// Passed after the longest wait, so it does not come back.
  final bool done;

  /// Marked attempts on the day [triedOn].
  final int tries;
  final int triedOn;

  ReviewEntry tried(int today) => ReviewEntry(
    step: step,
    due: due,
    done: done,
    tries: triedOn == today ? tries + 1 : 1,
    triedOn: today,
  );

  /// A pass before the sentence is due changes nothing, or replaying a pack
  /// would push every sentence three weeks out in one sitting.
  ReviewEntry passed(int today) {
    if (done || (step > 0 && due > today)) return this;
    if (step == 0 || (triedOn == today && tries >= 3)) {
      return _at(step: 1, due: today + reviewWaits.first);
    }
    if (step >= reviewWaits.length) {
      return _at(step: step, due: due, done: true);
    }
    return _at(step: step + 1, due: today + reviewWaits[step]);
  }

  ReviewEntry skipped(int today) => done
      ? this
      : _at(step: step == 0 ? 0 : 1, due: today + 1);

  ReviewEntry _at({required int step, required int due, bool done = false}) =>
      ReviewEntry(
        step: step,
        due: due,
        done: done,
        tries: tries,
        triedOn: triedOn,
      );

  /// How One pack words this entry on the day [today].
  String label(int today) {
    if (done) return 'Passed';
    final days = due - today;
    final when = days <= 0
        ? 'today'
        : days == 1
        ? 'tomorrow'
        : 'in $days days';
    if (step > 0) return 'Passed, back $when';
    return days <= 0 ? 'Not passed yet' : 'Skipped, back $when';
  }

  List<int> toJson() => [step, due, done ? 1 : 0, tries, triedOn];

  factory ReviewEntry.fromJson(List<dynamic> json) => ReviewEntry(
    step: json[0] as int,
    due: json[1] as int,
    done: json[2] == 1,
    tries: json[3] as int,
    triedOn: json[4] as int,
  );
}

/// The sentences a session could run today.
class ReadySentences {
  const ReadySentences(this.due, this.fresh);

  /// Back again, most overdue first.
  final List<PracticeItem> due;

  /// Never practised, in pack order.
  final List<PracticeItem> fresh;

  int get count => due.length + fresh.length;
  List<PracticeItem> get inOrder => [...due, ...fresh];
}

ReadySentences readySentences(
  List<Pack> packs,
  ReviewEntry? Function(PracticeItem) entry,
  int today,
) {
  final due = <(int, int, PracticeItem)>[];
  final fresh = <PracticeItem>[];
  final seen = <String>{};
  for (final pack in packs) {
    for (final sentence in pack.sentences) {
      final item = PracticeItem(pack, sentence);
      // A pack copied onto the phone may repeat one that is bundled.
      if (!seen.add(item.key)) continue;
      final e = entry(item);
      if (e == null) {
        fresh.add(item);
      } else if (!e.done && e.due <= today) {
        due.add((e.due, seen.length, item));
      }
    }
  }
  // The second field keeps pack order among equals; List.sort does not.
  due.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return ReadySentences([for (final d in due) d.$3], fresh);
}
