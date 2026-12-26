import 'package:material_ui/material_ui.dart';

import '../pack/pack.dart';
import '../review/history.dart';
import '../review/stats.dart';
import 'common.dart';

/// Practice time for seven days, the sentences passed and the words to work
/// on.
class ProgressScreen extends StatelessWidget {
  const ProgressScreen({
    super.key,
    required this.history,
    required this.unreadable,
    required this.packs,
    required this.passed,
    required this.scored,
    required this.now,
    required this.onStart,
    required this.onPractise,
  });

  /// Null while loading.
  final List<TryRecord>? history;

  /// The history is there and could not be read.
  final bool unreadable;
  final List<Pack> packs;
  final int passed;

  /// Whether attempts are marked, without which no word is ever named.
  final bool scored;
  final DateTime now;

  /// Null when there is nothing to practise.
  final VoidCallback? onStart;
  final void Function(List<PracticeItem>) onPractise;

  @override
  Widget build(BuildContext context) {
    final history = this.history;
    final empty = history != null && history.isEmpty;
    final words = history == null || !scored
        ? const <HardWord>[]
        : hardestWords(history, packs);
    return Scaffold(
      appBar: AppBar(title: const Text('Progress')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(8),
              children: [
                if (unreadable)
                  const _Sentence('Your practice history could not be read.')
                else if (history == null)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Semantics(
                        label: 'Loading your progress',
                        child: const CircularProgressIndicator(),
                      ),
                    ),
                  )
                else if (empty)
                  const _Sentence(
                    'Your practice time and hardest words show here once you '
                    'have practised.',
                  )
                else ...[
                  _Week(days: practisedByDay(history, now), now: now),
                  ListTile(
                    title: const Text('Sentences passed'),
                    trailing: Text(
                      '$passed',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  const SectionHeading('Hardest words'),
                  if (!scored)
                    const _Sentence(
                      'Hardest words need Scored practice, which you can set '
                      'up in Settings.',
                    )
                  else if (words.isEmpty)
                    const _Sentence(
                      'Words that scoring finds unclear show here.',
                    )
                  else
                    for (final word in words)
                      ListTile(
                        // Close rows, so that all five show above the button.
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        minTileHeight: 32,
                        minVerticalPadding: 4,
                        title: Text(
                          word.word,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                        trailing: Text(
                          '${word.misses} '
                          '${word.misses == 1 ? 'miss' : 'misses'}',
                        ),
                      ),
                ],
              ],
            ),
          ),
          if (empty || unreadable)
            _Action(label: 'Start practice', onPressed: onStart)
          else if (words.isNotEmpty)
            _Action(
              label: 'Practise these words',
              onPressed: () =>
                  onPractise(sentencesHolding(words, history!, packs)),
            ),
        ],
      ),
    );
  }
}

class _Sentence extends StatelessWidget {
  const _Sentence(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.all(16), child: Text(text));
}

class _Action extends StatelessWidget {
  const _Action({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
    child: BigButton(label: label, onPressed: onPressed),
  );
}

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// A bar for each of the last seven days, today at the right. TalkBack reads
/// it as one sentence in place of the bars.
class _Week extends StatelessWidget {
  const _Week({required this.days, required this.now});

  /// Oldest first.
  final List<Duration> days;
  final DateTime now;

  static const _barHeight = 72.0;

  /// The bars' full height stands for at least this long, so that one short
  /// try does not fill the chart.
  static const _leastScale = Duration(minutes: 5);

  static int _minutes(Duration d) => (d.inSeconds / 60).round();

  /// Practice too short to round to a minute still shows as practice.
  static String _figure(Duration d, {String under = '<1'}) =>
      d > Duration.zero && _minutes(d) == 0 ? under : '${_minutes(d)}';

  /// The days' rounded figures added up, so the total agrees with the bars.
  String get _headline {
    final total = days.fold(0, (sum, d) => sum + _minutes(d));
    if (total > 0) {
      return '$total ${total == 1 ? 'minute' : 'minutes'} in the last seven '
          'days';
    }
    return days.any((d) => d > Duration.zero)
        ? 'Under a minute in the last seven days'
        : 'No practice in the last seven days';
  }

  /// Calendar arithmetic, which a clock change cannot shift to another day.
  String _weekday(int index) => _weekdays[DateTime(
        now.year,
        now.month,
        now.day - (days.length - 1 - index),
      ).weekday -
      1];

  String get _spoken {
    if (days.every((d) => d == Duration.zero)) return '$_headline.';
    final each = [
      for (var i = 0; i < days.length; i++)
        '${i == days.length - 1 ? 'today' : _weekday(i)} '
            '${_figure(days[i], under: 'under 1')}',
    ];
    return '$_headline. Minutes by day: ${each.join(', ')}.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final longest = days.fold(_leastScale, (a, b) => b > a ? b : a);
    return Card.filled(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Semantics(
          container: true,
          label: _spoken,
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_headline, style: theme.textTheme.bodyLarge),
                const SizedBox(height: 12),
                // Capped so that three letters fit under each bar; the
                // headline above follows the phone's text size in full.
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.5,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < days.length; i++)
                        Expanded(
                          child: _Day(
                            figure: _figure(days[i]),
                            height: 2 +
                                _barHeight *
                                    days[i].inMilliseconds /
                                    longest.inMilliseconds,
                            name: _weekday(i).substring(0, 3),
                            today: i == days.length - 1,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Day extends StatelessWidget {
  const _Day({
    required this.figure,
    required this.height,
    required this.name,
    required this.today,
  });

  final String figure;
  final double height;
  final String name;
  final bool today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Column(
        children: [
          Text(figure, maxLines: 1, softWrap: false, style: style),
          Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            height: height,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(4),
              ),
            ),
          ),
          Text(
            name,
            maxLines: 1,
            softWrap: false,
            style: today
                ? style?.copyWith(fontWeight: FontWeight.bold)
                : style,
          ),
        ],
      ),
    );
  }
}
