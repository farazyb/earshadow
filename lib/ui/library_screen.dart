import 'package:material_ui/material_ui.dart';

import '../service/service_client.dart';
import '../service/service_controller.dart';

/// The curated library on the computer, and the packs it has finished.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.controller,
    required this.status,
    required this.onServer,
  });

  /// Builds the controller from the saved settings, so a saved change applies
  /// to the next action without restarting the app.
  final ServiceController Function() controller;
  final ValueNotifier<String> status;

  /// Opens the server settings; completes when they are closed.
  final Future<void> Function() onServer;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<LibraryItem>? _items;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final items = await widget.controller().loadLibrary();
      if (mounted) setState(() => _items = items);
    } on ServiceException catch (e) {
      widget.status.value = '${e.message}.';
    }
  }

  Future<void> _changeServer() async {
    await widget.onServer();
    if (!mounted) return;
    widget.status.value = '';
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Get more recordings')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Semantics(
              header: true,
              child: Text('Practice library',
                  style: Theme.of(context).textTheme.titleLarge),
            ),
            ValueListenableBuilder<String>(
              valueListenable: widget.status,
              builder: (_, text, _) => text.isEmpty
                  ? const SizedBox.shrink()
                  : Semantics(liveRegion: true, child: Text(text)),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 64,
              child: FilledButton(
                onPressed: () => widget.controller().readLibraryAloud(),
                child: const Text('Read the library aloud'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 64,
              child: FilledButton.tonal(
                onPressed: () => widget.controller().syncPacks(),
                child: const Text('Download finished packs'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 64,
              child: OutlinedButton(
                onPressed: _changeServer,
                child: const Text('Server settings'),
              ),
            ),
            if (items != null)
              for (var i = 0; i < items.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton(
                    onPressed: () => widget.controller().processLibraryItem(items[i]),
                    child: Text(
                      'Make a pack from ${items[i].title}'
                      '${items[i].minutes == null ? '' : ', about ${items[i].minutes} minutes'}',
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
