import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../engine/ports.dart';
import '../pack/pack.dart';
import '../review/schedule.dart';
import 'common.dart';

/// One pack's sentences: tap one to hear it, or practise the whole pack in
/// order.
class PackScreen extends StatefulWidget {
  const PackScreen({
    super.key,
    required this.pack,
    required this.loadMastery,
    required this.review,
    required this.today,
    required this.preview,
    required this.stopPreview,
    required this.onPractise,
    this.onRemove,
  });

  final Pack pack;
  final Future<Map<String, Mastery>> Function() loadMastery;

  /// Null for a sentence never practised.
  final ReviewEntry? Function(Sentence) review;

  /// The day the sentences' next days are told from, as [dayOf] counts.
  final int today;
  final Future<void> Function(Pack, Sentence) preview;
  final Future<void> Function() stopPreview;
  final VoidCallback onPractise;

  /// Null for a pack that came with the app.
  final Future<void> Function()? onRemove;

  @override
  State<PackScreen> createState() => _PackScreenState();
}

class _PackScreenState extends State<PackScreen> {
  Map<String, Mastery> _mastery = const {};

  @override
  void initState() {
    super.initState();
    widget.loadMastery().then((m) {
      if (mounted) setState(() => _mastery = m);
    });
  }

  @override
  void dispose() {
    unawaited(widget.stopPreview());
    super.dispose();
  }

  Future<void> _confirmRemove(Future<void> Function() remove) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${widget.pack.title}?'),
        content: const Text(
          'Its sentences and your progress on them are deleted from this '
          'phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    // The player may still hold the file of the sentence heard last.
    await widget.stopPreview();
    try {
      await remove();
      if (mounted) navigator.pop();
    } on Object {
      messenger.showSnackBar(
        const SnackBar(content: Text('The phone could not remove this pack.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pack = widget.pack;
    final passed =
        pack.sentences.where((s) => _mastery[s.id] == Mastery.mastered).length;
    return Scaffold(
      appBar: AppBar(
        title: Text(pack.title),
        actions: [
          if (widget.onRemove case final remove?)
            IconButton(
              tooltip: 'Remove this pack',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _confirmRemove(remove),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '$passed of ${pack.sentences.length} passed. '
                'Tap a sentence to hear it.',
              ),
            ),
            Expanded(
              child: ListView.separated(
                itemCount: pack.sentences.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final sentence = pack.sentences[i];
                  return ListTile(
                    title: Text(sentence.text),
                    subtitle: Text(
                      widget.review(sentence)?.label(widget.today) ?? 'New',
                    ),
                    trailing: const Icon(Icons.volume_up_outlined),
                    onTap: () => widget.preview(pack, sentence),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: BigButton(
                label: 'Practise this pack',
                onPressed: widget.onPractise,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
