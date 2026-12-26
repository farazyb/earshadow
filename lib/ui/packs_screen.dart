import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../pack/pack.dart';

/// Each pack with how much of it is passed, and the way to get more.
class PacksScreen extends StatelessWidget {
  const PacksScreen({
    super.key,
    required this.packs,
    required this.passed,
    required this.status,
    required this.onOpen,
    required this.onAdd,
    required this.onGetMore,
  });

  final List<Pack> packs;
  final int Function(Pack) passed;

  /// The state of a running download, empty when nothing was said.
  final ValueListenable<String> status;
  final void Function(Pack) onOpen;
  final VoidCallback onAdd;
  final VoidCallback onGetMore;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Packs')),
      body: ListView(
        padding: const EdgeInsets.all(8),
        children: [
          for (final pack in packs)
            Card.filled(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                title: Text(pack.title),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${passed(pack)} of ${pack.sentences.length} passed',
                    ),
                    const SizedBox(height: 8),
                    ExcludeSemantics(
                      child: LinearProgressIndicator(
                        value: passed(pack) / pack.sentences.length,
                      ),
                    ),
                  ],
                ),
                onTap: () => onOpen(pack),
              ),
            ),
          ValueListenableBuilder<String>(
            valueListenable: status,
            builder: (_, text, _) => text.isEmpty
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.all(16),
                    child: Semantics(liveRegion: true, child: Text(text)),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: SizedBox(
              height: 56,
              child: FilledButton.tonal(
                onPressed: onAdd,
                child: const Text('Add my sentences'),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: SizedBox(
              height: 56,
              child: OutlinedButton(
                onPressed: onGetMore,
                child: const Text('Get more recordings'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
