import 'package:material_ui/material_ui.dart';

import '../pack/pack.dart';

/// The app's one screen: choose a pack, start the session.
///
/// Built for TalkBack: the heading, each pack and the main button speak their
/// own labels, and the main button is a tall bar at the bottom so it is easy
/// to find by touch.
class SetupScreen extends StatefulWidget {
  const SetupScreen({
    super.key,
    required this.loadPacks,
    required this.start,
    required this.stop,
    required this.lastPackId,
    this.openLibrary,
    this.openScoring,
    this.packsChanged,
  });

  final Future<List<Pack>> Function() loadPacks;
  final Future<void> Function(Pack) start;
  final Future<void> Function() stop;
  final Future<String?> Function() lastPackId;

  /// Opens the library and server screen; the button is left out when null.
  final VoidCallback? openLibrary;

  /// Opens the scoring settings screen; the button is left out when null.
  final VoidCallback? openScoring;

  /// Fires when a pack was downloaded, so the list reloads.
  final Listenable? packsChanged;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  List<Pack>? _packs;
  String? _selectedId;
  bool _running = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.packsChanged?.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.packsChanged?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final packs = await widget.loadPacks();
      final last = await widget.lastPackId();
      setState(() {
        _packs = packs;
        _selectedId = packs.any((p) => p.id == last)
            ? last
            : (packs.isEmpty ? null : packs.first.id);
      });
    } on Object catch (e) {
      setState(() => _error = 'Could not load practice material: $e');
    }
  }

  Future<void> _start() async {
    final pack = _packs!.firstWhere((p) => p.id == _selectedId);
    setState(() => _error = null);
    try {
      await widget.start(pack);
      setState(() => _running = true);
    } on Object catch (e) {
      setState(() => _error = 'Could not start the session: $e');
    }
  }

  Future<void> _stop() async {
    await widget.stop();
    setState(() => _running = false);
  }

  @override
  Widget build(BuildContext context) {
    final packs = _packs;
    return Scaffold(
      appBar: AppBar(title: const Text('Screenless shadowing')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Practice material',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (packs == null && _error == null)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Semantics(
                      label: 'Loading practice material',
                      child: const CircularProgressIndicator(),
                    ),
                  ),
                ),
              if (packs != null && packs.isEmpty)
                const Text('No practice material found.'),
              if (packs != null && packs.isNotEmpty)
                Expanded(
                  child: RadioGroup<String>(
                    groupValue: _selectedId,
                    onChanged: (v) {
                      if (!_running) setState(() => _selectedId = v);
                    },
                    child: ListView(
                      children: [
                        for (final p in packs)
                          RadioListTile<String>(
                            value: p.id,
                            title: Text(p.title),
                            subtitle: Text(
                              '${p.sentences.length} sentences, ${p.language}',
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (_error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              if (_running)
                Semantics(
                  liveRegion: true,
                  child: const Text(
                    'Session running. You can turn the screen off. '
                    'Earbud button: one press repeats, two press next, '
                    'three press back.',
                  ),
                ),
              if (widget.openLibrary != null && !_running) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: widget.openLibrary,
                  child: const Text('Library and server'),
                ),
              ],
              if (widget.openScoring != null && !_running) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: widget.openScoring,
                  child: const Text('Scoring settings'),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                height: 96,
                child: _running
                    ? FilledButton(
                        onPressed: _stop,
                        child: const Text('Stop session'),
                      )
                    : FilledButton(
                        onPressed: _selectedId == null ? null : _start,
                        child: const Text('Start session'),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
