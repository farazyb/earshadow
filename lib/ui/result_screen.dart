import 'package:material_ui/material_ui.dart';

import '../audio/session_control.dart';
import 'common.dart';

/// What the session that just ended added up to.
class ResultScreen extends StatelessWidget {
  const ResultScreen({
    super.key,
    required this.ended,
    required this.onDone,
    required this.onCarryOn,
  });

  final SessionEnded ended;
  final VoidCallback onDone;
  /// Null when nothing is left to practise.
  final VoidCallback? onCarryOn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = ended.summary;
    final count = summary.passed;
    final sentences = count == 1 ? 'sentence' : 'sentences';
    final word = summary.hardestWord;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onDone();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Session done'),
          automaticallyImplyLeading: false,
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ListView(
                    children: [
                      CountCard(
                        count: '$count',
                        lines: [
                          '$sentences passed',
                          'in ${minutesPractised(ended.practised)}',
                        ],
                      ),
                      ListTile(
                        title: const Text('Back tomorrow'),
                        trailing: Text(
                          '${summary.backTomorrow}',
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      if (word != null)
                        ListTile(
                          title: const Text('Hardest word'),
                          trailing: Text(
                            word,
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                    ],
                  ),
                ),
                BigButton(label: 'Done', onPressed: onDone),
                if (onCarryOn != null) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 80,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        textStyle: theme.textTheme.titleLarge,
                      ),
                      onPressed: onCarryOn,
                      child: const Text('Carry on'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
