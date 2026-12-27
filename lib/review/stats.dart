/// What the Progress screen counts from the practice history. See
/// docs/review.md.
library;

import '../pack/pack.dart';
import 'history.dart';
import 'schedule.dart';

/// How many of the words most often named unclear are listed.
const hardWordCount = 5;

/// Practice time on each of the seven days up to [now], oldest first.
List<Duration> practisedByDay(List<TryRecord> history, DateTime now) {
  final today = dayOf(now);
  final days = List.filled(7, Duration.zero);
  for (final record in history) {
    final ago = today - dayOf(record.time);
    if (ago < 0 || ago >= days.length) continue;
    days[days.length - 1 - ago] += Duration(
      milliseconds: (record.seconds * 1000).round(),
    );
  }
  return days;
}

/// A word and how often scoring named it unclear.
class HardWord {
  const HardWord(this.word, this.misses);

  final String word;
  final int misses;
}

/// Unicode letters, or an accented word would fall apart and its pieces match
/// other words.
final _word = RegExp(r"\p{L}+(?:['’-]\p{L}+)*", unicode: true);

String _fold(String word) => word.toLowerCase().replaceAll('’', "'");

Set<String> _wordsOf(String text) => {
  for (final match in _word.allMatches(text)) _fold(match[0]!),
};

/// The words most often named unclear, the latest of equals first.
///
/// A word counts only where the sentence it was named on is still on the phone
/// and holds it, so that every listed word has something to practise: the
/// model's answer is free text.
List<HardWord> hardestWords(List<TryRecord> history, List<Pack> packs) {
  final sentences = {
    for (final pack in packs)
      for (final s in pack.sentences) PracticeItem(pack, s).key: s.text,
  };
  final misses = <String, int>{};
  final latest = <String, int>{};
  final spelled = <String, String>{};
  for (var i = 0; i < history.length; i++) {
    final record = history[i];
    final named = _word.firstMatch(record.unclearWord ?? '')?[0];
    final text = sentences['${record.packId}/${record.sentenceId}'];
    if (named == null || text == null) continue;
    final word = _fold(named);
    if (!_wordsOf(text).contains(word)) continue;
    misses[word] = (misses[word] ?? 0) + 1;
    latest[word] = i;
    // A capital may only mean the word opened its sentence, so once seen
    // without one it stays that way.
    if (spelled[word] != word) spelled[word] = named.replaceAll('’', "'");
  }
  final ranked = misses.keys.toList()
    ..sort(
      (a, b) => misses[a] != misses[b]
          ? misses[b]! - misses[a]!
          : latest[b]! - latest[a]!,
    );
  return [
    for (final word in ranked.take(hardWordCount))
      HardWord(spelled[word]!, misses[word]!),
  ];
}

/// Every sentence holding one of [words], in the order to practise them: those
/// a word was missed on first, then by the harder word, then pack order. A
/// timed session may not reach the end, so the order decides what is left out.
List<PracticeItem> sentencesHolding(
  List<HardWord> words,
  List<TryRecord> history,
  List<Pack> packs,
) {
  final ranks = {
    for (var i = 0; i < words.length; i++) _fold(words[i].word): i,
  };
  final missed = <String>{
    for (final r in history)
      '${r.packId}/${r.sentenceId}/${_fold(r.unclearWord ?? '')}',
  };
  final found = <(int, int, int, PracticeItem)>[];
  final seen = <String>{};
  for (final pack in packs) {
    for (final sentence in pack.sentences) {
      final item = PracticeItem(pack, sentence);
      // A pack copied onto the phone may repeat one that is bundled.
      if (!seen.add(item.key)) continue;
      final held = _wordsOf(sentence.text).where(ranks.containsKey).toList();
      if (held.isEmpty) continue;
      final hardest = held.map((w) => ranks[w]!).reduce((a, b) => a < b ? a : b);
      final missedHere = held.any((w) => missed.contains('${item.key}/$w'));
      found.add((missedHere ? 0 : 1, hardest, seen.length, item));
    }
  }
  found.sort(
    (a, b) => a.$1 != b.$1
        ? a.$1 - b.$1
        : a.$2 != b.$2
        ? a.$2 - b.$2
        : a.$3 - b.$3,
  );
  return [for (final f in found) f.$4];
}
