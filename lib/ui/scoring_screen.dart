import 'package:material_ui/material_ui.dart';

/// The OpenRouter key and the scoring switch.
class ScoringScreen extends StatefulWidget {
  const ScoringScreen({
    super.key,
    required this.initialKey,
    required this.initialEnabled,
    required this.save,
  });

  final String initialKey;
  final bool initialEnabled;
  final Future<void> Function(String key, bool enabled) save;

  @override
  State<ScoringScreen> createState() => _ScoringScreenState();
}

class _ScoringScreenState extends State<ScoringScreen> {
  late final _key = TextEditingController(text: widget.initialKey);
  late bool _enabled = widget.initialEnabled;
  String _message = '';

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_enabled && _key.text.trim().isEmpty) {
      setState(() => _message = 'Scoring needs an OpenRouter key. '
          'Enter one or turn scoring off.');
      return;
    }
    await widget.save(_key.text, _enabled);
    setState(() => _message = _enabled
        ? 'Saved. Scoring is on for the next session.'
        : 'Saved. Scoring is off.');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scoring')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Semantics(
              header: true,
              child: Text('Score my attempts',
                  style: Theme.of(context).textTheme.titleLarge),
            ),
            const Text(
              'After each sentence the app records you and an audio model on '
              'OpenRouter marks vocabulary, pronunciation and fluency. A '
              'sentence passes at an average of 70. Press next twice to skip '
              'one you have not passed.',
            ),
            SwitchListTile(
              title: const Text('Score my attempts'),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            TextField(
              controller: _key,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'OpenRouter key'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _save,
              child: const Text('Save scoring settings'),
            ),
            if (_message.isNotEmpty)
              Semantics(liveRegion: true, child: Text(_message)),
          ],
        ),
      ),
    );
  }
}
