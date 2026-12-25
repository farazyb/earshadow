import 'package:material_ui/material_ui.dart';

import '../scoring/scoring_settings.dart';

/// The OpenRouter key, the scoring switch, the pass mark and the microphone.
class ScoringScreen extends StatefulWidget {
  const ScoringScreen({
    super.key,
    required this.initialKey,
    required this.initialEnabled,
    required this.initialPassScore,
    required this.initialPhoneMic,
    required this.save,
  });

  final String initialKey;
  final bool initialEnabled;
  final int initialPassScore;
  final bool initialPhoneMic;
  final Future<void> Function(
    String key,
    bool enabled,
    int passScore,
    bool phoneMic,
  ) save;

  @override
  State<ScoringScreen> createState() => _ScoringScreenState();
}

class _ScoringScreenState extends State<ScoringScreen> {
  late final _key = TextEditingController(text: widget.initialKey);
  late final _pass =
      TextEditingController(text: widget.initialPassScore.toString());
  late bool _enabled = widget.initialEnabled;
  late bool _phoneMic = widget.initialPhoneMic;
  String _message = '';

  @override
  void dispose() {
    _key.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final pass = int.tryParse(_pass.text.trim());
    if (pass == null ||
        pass < ScoringSettings.minPassScore ||
        pass > ScoringSettings.maxPassScore) {
      setState(() => _message = 'The pass mark must be a number from '
          '${ScoringSettings.minPassScore} to ${ScoringSettings.maxPassScore}.');
      return;
    }
    if (_enabled && _key.text.trim().isEmpty) {
      setState(() => _message = 'Scoring needs an OpenRouter key. '
          'Enter one or turn scoring off.');
      return;
    }
    try {
      await widget.save(_key.text, _enabled, pass, _phoneMic);
    } on Object catch (e) {
      // The type only: the message of a storage error can carry the value.
      debugPrint('[scoring] save failed: ${e.runtimeType}');
      setState(() => _message =
          'Could not save. This phone could not store the key.');
      return;
    }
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
              'sentence passes at the pass mark, an average out of 100. Press '
              'next twice to skip one you have not passed; skipped sentences '
              'come back at the end.',
            ),
            SwitchListTile(
              title: const Text('Score my attempts'),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            SwitchListTile(
              title: const Text('Record with the phone microphone'),
              subtitle: const Text(
                'Keeps earbuds out of call mode while you speak.',
              ),
              value: _phoneMic,
              onChanged: (v) => setState(() => _phoneMic = v),
            ),
            TextField(
              controller: _key,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'OpenRouter key'),
            ),
            TextField(
              controller: _pass,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Pass mark out of 100'),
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
