import 'package:material_ui/material_ui.dart';

import '../pack/pack.dart';
import 'common.dart';

/// What Start practice will run, and Start practice.
class TodayScreen extends StatelessWidget {
  const TodayScreen({
    super.key,
    required this.pack,
    required this.passed,
    required this.loading,
    required this.scored,
    required this.hasKey,
    required this.error,
    required this.onStart,
    required this.onChangePack,
    required this.onChangeMode,
  });

  /// Null while loading and when there is nothing to practise.
  final Pack? pack;
  final int passed;
  final bool loading;
  final bool scored;
  final bool hasKey;
  final String? error;
  final VoidCallback onStart;
  final VoidCallback onChangePack;
  final VoidCallback onChangeMode;

  @override
  Widget build(BuildContext context) {
    final pack = this.pack;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Today')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(8),
              children: [
                if (loading)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Semantics(
                        label: 'Loading practice material',
                        child: const CircularProgressIndicator(),
                      ),
                    ),
                  ),
                if (!loading && pack == null && error == null)
                  const ListTile(title: Text('No practice material found.')),
                if (pack != null) ...[
                  Card.filled(
                    child: ListTile(
                      title: Text(pack.title, style: theme.textTheme.titleLarge),
                      subtitle: Text(
                        '$passed of ${pack.sentences.length} sentences passed',
                      ),
                      trailing: const Text('Change'),
                      onTap: onChangePack,
                    ),
                  ),
                  const SectionHeading('How you practise'),
                  ListTile(
                    title: Text(scored ? 'Scored' : 'Just repeat'),
                    subtitle: Text(
                      !scored
                          ? 'The sentence loops with time for you to speak.'
                          : hasKey
                              ? 'You are recorded and marked.'
                              : 'Needs an OpenRouter key. Until then the '
                                  'sentence just repeats.',
                    ),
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
              onPressed: pack == null ? null : onStart,
            ),
          ),
        ],
      ),
    );
  }
}
