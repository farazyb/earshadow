import 'package:material_ui/material_ui.dart';

import '../review/schedule.dart';
import '../scoring/scoring_settings.dart';
import 'common.dart';
import 'settings_screen.dart';

/// The session lengths on offer, in minutes.
const sessionMinutes = [5, 10, 20];
const defaultSessionMinutes = 10;

/// What Start practice will run, and Start practice.
class TodayScreen extends StatelessWidget {
  const TodayScreen({
    super.key,
    required this.ready,
    required this.minutes,
    required this.onMinutes,
    required this.mode,
    required this.hasKey,
    required this.error,
    required this.onStart,
    required this.onChangeMode,
  });

  /// Null while loading.
  final ReadySentences? ready;
  final int minutes;
  final void Function(int) onMinutes;
  final PracticeMode mode;
  final bool hasKey;
  final String? error;
  final VoidCallback onStart;
  final VoidCallback onChangeMode;

  @override
  Widget build(BuildContext context) {
    final ready = this.ready;
    final theme = Theme.of(context);
    final count = ready?.count ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Today')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(8),
              children: [
                if (ready == null && error == null)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Semantics(
                        label: 'Loading practice material',
                        child: const CircularProgressIndicator(),
                      ),
                    ),
                  ),
                if (ready != null) ...[
                  CountCard(
                    count: '$count',
                    lines: [
                      count == 1 ? 'sentence ready' : 'sentences ready',
                      if (count > 0)
                        '${ready.due.length} back again, '
                            '${ready.fresh.length} new',
                    ],
                  ),
                  if (count == 0)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Nothing is due today. You can still practise a pack '
                        'from Packs.',
                      ),
                    ),
                  const SectionHeading('How long'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SegmentedButton<int>(
                      segments: [
                        for (final m in sessionMinutes)
                          ButtonSegment(value: m, label: Text('$m min')),
                      ],
                      selected: {minutes},
                      onSelectionChanged: (s) => onMinutes(s.first),
                    ),
                  ),
                  const SectionHeading('How you practise'),
                  ListTile(
                    title: Text(practiceModeName(mode)),
                    subtitle: Text(switch (mode) {
                      PracticeMode.scored when hasKey =>
                        'You are recorded and marked.',
                      PracticeMode.scored =>
                        'Needs an OpenRouter key. Until then the sentence '
                            'just repeats.',
                      PracticeMode.hearYourself =>
                        'Your try is played back to you. Next counts it as '
                            'passed.',
                      PracticeMode.justRepeat =>
                        'The sentence loops with time for you to speak. Next '
                            'counts it as passed.',
                    }),
                    trailing: const Text('Change'),
                    onTap: onChangeMode,
                  ),
                ],
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: BigButton(
              label: 'Start practice',
              onPressed: count == 0 ? null : onStart,
            ),
          ),
        ],
      ),
    );
  }
}
