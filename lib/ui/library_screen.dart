import 'package:material_ui/material_ui.dart';

import '../service/service_client.dart';
import '../service/service_controller.dart';

/// The curated library and the server settings.
///
/// Cleartext HTTP is allowed because the service sits on the home network or
/// a Tailscale link; the token still travels with each request.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.controller,
    required this.status,
    required this.initialUrl,
    required this.initialToken,
    required this.saveSettings,
  });

  /// Builds the controller from the saved settings, so a saved change applies
  /// to the next action without restarting the app.
  final ServiceController Function() controller;
  final ValueNotifier<String> status;
  final String initialUrl;
  final String initialToken;
  final Future<void> Function(String url, String token) saveSettings;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late final _url = TextEditingController(text: widget.initialUrl);
  late final _token = TextEditingController(text: widget.initialToken);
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

  Future<void> _save() async {
    await widget.saveSettings(_url.text, _token.text);
    widget.status.value = 'Server settings saved.';
    await _refresh();
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Library')),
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
            const SizedBox(height: 24),
            Semantics(
              header: true,
              child: Text('Server', style: Theme.of(context).textTheme.titleMedium),
            ),
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'Server address'),
            ),
            TextField(
              controller: _token,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Access token'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: _save, child: const Text('Save server settings')),
          ],
        ),
      ),
    );
  }
}
