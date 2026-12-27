import 'voice_command.dart';

/// Matches a recogniser's text to a command by how it sounds, not how it is
/// spelled: an accent turns "Coach, pause" into "Couch pose" or "Coach Paul's".

/// How far a text may sit from a command and still be it, as a share of the
/// command's length, and how much closer than the next command it must be.
const _limit = 0.34;
const _margin = 0.05;

/// Spellings the recogniser gives one command beyond its own words.
const _alsoWritten = {
  VoiceCommand.pause: ['pose', 'paws'],
};

const _respellings = [
  ('tch', 'C'), ('ch', 'C'), ('sh', 'C'), ('ph', 'f'), ('ck', 'k'),
  ('qu', 'k'), ('ou', 'o'), ('oa', 'o'), ('au', 'o'), ('aw', 'o'),
  ('ea', 'i'), ('ee', 'i'), ('x', 'ks'), ('q', 'k'), ('g', 'k'),
  ('c', 'k'), ('z', 's'), ('b', 'p'), ('d', 't'), ('v', 'f'),
  ('j', 'C'), ('e', 'i'),
];

/// A rough sound key: letters that sound alike share one ("C" is the ch and
/// sh sound), and doubled sounds count once.
String soundKey(String text) {
  var key = text.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
  for (final (from, to) in _respellings) {
    key = key.replaceAll(from, to);
  }
  return key.replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
}

bool _vowel(String c) => 'aiou'.contains(c);

/// Edit distance in which vowels cost half, and the hissed and stopped sounds
/// an accent swaps for each other cost less than other consonants.
double _distance(String a, String b) {
  double gap(String c) => _vowel(c) ? 0.5 : 1;
  double swap(String x, String y) {
    if (x == y) return 0;
    if (_vowel(x) && _vowel(y)) return 0.4;
    if ('Cst'.contains(x) && 'Cst'.contains(y)) return 0.5;
    return 1;
  }

  var above = List<double>.filled(b.length + 1, 0);
  for (var j = 1; j <= b.length; j++) {
    above[j] = above[j - 1] + gap(b[j - 1]);
  }
  for (var i = 1; i <= a.length; i++) {
    final row = List<double>.filled(b.length + 1, 0);
    row[0] = above[0] + gap(a[i - 1]);
    for (var j = 1; j <= b.length; j++) {
      var best = above[j - 1] + swap(a[i - 1], b[j - 1]);
      final drop = above[j] + gap(a[i - 1]);
      final add = row[j - 1] + gap(b[j - 1]);
      if (drop < best) best = drop;
      if (add < best) best = add;
      row[j] = best;
    }
    above = row;
  }
  return above[b.length];
}

final _wake = soundKey(wakeWord);

/// Each command's distance from [heard], nearest first.
List<(VoiceCommand, double)> _ranked(String heard, String lead) {
  final ranked = [
    for (final command in VoiceCommand.values)
      (
        command,
        [command.words, ...?_alsoWritten[command]].map((words) {
          final pattern = lead + soundKey(words);
          return _distance(heard, pattern) / pattern.length;
        }).reduce((a, b) => a < b ? a : b),
      ),
  ];
  return ranked..sort((a, b) => a.$2.compareTo(b.$2));
}

VoiceCommand? _clearWinner(List<(VoiceCommand, double)> ranked) =>
    ranked[0].$2 <= _limit && ranked[1].$2 - ranked[0].$2 >= _margin
    ? ranked[0].$1
    : null;

/// What a text heard by the recogniser holds.
class SoundMatch {
  /// The wake word and this command.
  const SoundMatch.command(VoiceCommand this.command);

  /// The wake word, alone or with words that are no command.
  const SoundMatch.wakeOnly() : command = null;

  final VoiceCommand? command;
}

/// The wake word with a command, the wake word alone, or null for other speech.
SoundMatch? matchWithWakeWord(String text) {
  final heard = soundKey(text);
  // The wake word starts with a k sound; without it, words such as "next" in
  // ordinary speech would be commands.
  if (!heard.startsWith('k')) return null;
  final command = _clearWinner(_ranked(heard, _wake));
  if (command != null) return SoundMatch.command(command);
  final words = text
      .toLowerCase()
      .replaceAll(RegExp('[^a-z ]'), '')
      .split(' ')
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty || words.length > 4) return null;
  final head = soundKey(words.first);
  return head.startsWith('k') && _distance(head, _wake) <= 1
      ? const SoundMatch.wakeOnly()
      : null;
}

/// A command said without the wake word, which only counts just after the app
/// asked to hear it again.
VoiceCommand? matchBareCommand(String text) {
  final heard = soundKey(text);
  return heard.isEmpty ? null : _clearWinner(_ranked(heard, ''));
}

/// Whether [text] sounds more like part of [sentence], the one being
/// practised, than like anything said to the app: then it is the learner's try.
/// [bare] also weighs commands without the wake word.
bool soundsLikeSentence(String text, String sentence, {bool bare = false}) {
  final heard = soundKey(text);
  if (heard.isEmpty) return false;
  var command = _distance(heard, _wake) / _wake.length;
  for (final ranked in [
    _ranked(heard, _wake),
    if (bare) _ranked(heard, ''),
  ]) {
    if (ranked.first.$2 < command) command = ranked.first.$2;
  }

  final words = sentence.split(RegExp(r'\s+'));
  final said = text.trim().split(RegExp(r'\s+')).length;
  // A try may hold only part of the sentence, so runs of about as many words
  // as were heard are compared too.
  final runs = [
    sentence,
    for (var length = said - 1; length <= said + 1; length++)
      if (length > 0 && length < words.length)
        for (var at = 0; at + length <= words.length; at++)
          words.sublist(at, at + length).join(' '),
  ];
  return runs.any((run) {
    final key = soundKey(run);
    return key.isNotEmpty && _distance(heard, key) / key.length < command;
  });
}
