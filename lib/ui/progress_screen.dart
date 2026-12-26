import 'package:material_ui/material_ui.dart';

import '../pack/pack.dart';
import 'common.dart';

/// Sentences passed so far, in all and by pack.
class ProgressScreen extends StatelessWidget {
  const ProgressScreen({
    super.key,
    required this.packs,
    required this.passed,
    required this.onStart,
  });

  final List<Pack> packs;
  final int Function(Pack) passed;

  /// Null when there is nothing to practise.
  final VoidCallback? onStart;

  @override
  Widget build(BuildContext context) {
    final total = packs.fold(0, (sum, pack) => sum + passed(pack));
    return Scaffold(
      appBar: AppBar(title: const Text('Progress')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(8),
              children: [
                if (total == 0)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Sentences you pass show here.'),
                  )
                else ...[
                  CountCard(
                    count: '$total',
                    lines: [total == 1 ? 'sentence passed' : 'sentences passed'],
                  ),
                  const SectionHeading('By pack'),
                  for (final pack in packs)
                    ListTile(
                      title: Text(pack.title),
                      trailing: Text(
                        '${passed(pack)} of ${pack.sentences.length}',
                      ),
                    ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: BigButton(label: 'Start practice', onPressed: onStart),
          ),
        ],
      ),
    );
  }
}
