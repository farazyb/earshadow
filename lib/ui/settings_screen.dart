import 'package:material_ui/material_ui.dart';

import '../meaning/meaning_models.dart';
import '../meaning/meaning_settings.dart';
import '../scoring/scoring_settings.dart';
import 'commands_screen.dart';
import 'common.dart';
import 'meaning_picker.dart';

/// How you practise, the key and pass mark, new sentences, the microphone and
/// the server.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.scoring,
    required this.meaning,
    required this.models,
    required this.serverAddress,
    required this.onChanged,
    required this.onServer,
  });

  /// Null while the saved settings are being read.
  final ScoringSettings? scoring;
  final MeaningSettings meaning;
  final MeaningModels models;
  final String serverAddress;
  final VoidCallback onChanged;
  final VoidCallback onServer;

  @override
  Widget build(BuildContext context) {
    final scoring = this.scoring;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          if (scoring != null) ...[
            const SectionHeading('How you practise'),
            PracticeModePicker(
              mode: scoring.mode,
              onChanged: (mode) async {
                await scoring.setMode(mode);
                onChanged();
              },
            ),
            if (scoring.mode == PracticeMode.scored) ...[
              ListTile(
                title: const Text('OpenRouter key'),
                subtitle: Text(scoring.hasKey ? 'Saved' : 'Not set'),
                onTap: () => _editKey(context, scoring),
              ),
              ListTile(
                title: const Text('Pass mark'),
                subtitle: Text('${scoring.passScore} of 100'),
                onTap: () => _editPassMark(context, scoring),
              ),
            ],
          ],
          const SectionHeading('New sentences'),
          MeaningLanguageTile(settings: meaning, models: models),
          SwitchListTile(
            title: const Text('Play slowly first'),
            subtitle: const Text(
              'At 75% speed, with a turn to say it that is not scored.',
            ),
            value: meaning.slowFirst,
            onChanged: (v) async {
              await meaning.setSlowFirst(v);
              onChanged();
            },
          ),
          if (scoring != null) ...[
            const SectionHeading('Sound and control'),
            SwitchListTile(
              title: const Text('Record with the phone microphone'),
              subtitle: const Text(
                'Keeps earbuds out of call mode while you speak.',
              ),
              value: scoring.phoneMic,
              onChanged: (v) async {
                await scoring.setPhoneMic(v);
                onChanged();
              },
            ),
          ],
          ListTile(
            title: const Text('What you can say'),
            subtitle: const Text('Voice commands and earbud presses'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const CommandsScreen()),
            ),
          ),
          const SectionHeading('Your computer'),
          ListTile(
            title: const Text('Server'),
            subtitle: Text(serverAddress.isEmpty ? 'Not set' : serverAddress),
            onTap: onServer,
          ),
        ],
      ),
    );
  }

  Future<void> _editKey(BuildContext context, ScoringSettings scoring) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _EditDialog(
        title: 'OpenRouter key',
        label: 'OpenRouter key',
        help: 'Each sentence you record goes to OpenRouter to be marked. '
            'Leave it empty to remove the key.',
        initial: '',
        secret: true,
        save: (value) async {
          try {
            await scoring.setKey(value);
          } on Object catch (e) {
            // The type only: the message of a storage error can carry the
            // value.
            debugPrint('[scoring] save failed: ${e.runtimeType}');
            return 'Could not save. This phone could not store the key.';
          }
          return null;
        },
      ),
    );
    onChanged();
  }

  Future<void> _editPassMark(
    BuildContext context,
    ScoringSettings scoring,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _EditDialog(
        title: 'Pass mark',
        label: 'Pass mark out of 100',
        help: 'A sentence passes when the average of its marks reaches this.',
        initial: '${scoring.passScore}',
        keyboardType: TextInputType.number,
        save: (value) async {
          final pass = int.tryParse(value.trim());
          if (pass == null ||
              pass < ScoringSettings.minPassScore ||
              pass > ScoringSettings.maxPassScore) {
            return 'The pass mark must be a number from '
                '${ScoringSettings.minPassScore} to '
                '${ScoringSettings.maxPassScore}.';
          }
          await scoring.setPassScore(pass);
          return null;
        },
      ),
    );
    onChanged();
  }
}

/// The name of each way to practise, as the screens show it.
String practiceModeName(PracticeMode mode) => switch (mode) {
  PracticeMode.scored => 'Scored',
  PracticeMode.hearYourself => 'Hear yourself',
  PracticeMode.justRepeat => 'Just repeat',
};

/// The three ways to practise, with a line saying what the chosen one does.
class PracticeModePicker extends StatelessWidget {
  const PracticeModePicker({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  final PracticeMode mode;
  final void Function(PracticeMode mode) onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<PracticeMode>(
            // A third of a narrow screen has no room for a tick, and the
            // usual side padding would break "Hear yourself" in two.
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
            ),
            segments: [
              for (final m in PracticeMode.values)
                ButtonSegment(
                  value: m,
                  label: Text(practiceModeName(m), textAlign: TextAlign.center),
                ),
            ],
            selected: {mode},
            onSelectionChanged: (s) => onChanged(s.single),
          ),
          const SizedBox(height: 8),
          Text(switch (mode) {
            PracticeMode.scored =>
              'You are recorded and marked, and pass a sentence to move on. '
                  'Needs an OpenRouter key.',
            PracticeMode.hearYourself =>
              'Your try is played back to you. No key, no marks.',
            PracticeMode.justRepeat =>
              'The sentence loops with time for you to speak. No key, no '
                  'marks.',
          }),
        ],
      ),
    );
  }
}

/// One text value with Save; [save] returns why it was refused, or null.
class _EditDialog extends StatefulWidget {
  const _EditDialog({
    required this.title,
    required this.label,
    required this.help,
    required this.initial,
    required this.save,
    this.secret = false,
    this.keyboardType,
  });

  final String title;
  final String label;
  final String help;
  final String initial;
  final Future<String?> Function(String) save;
  final bool secret;
  final TextInputType? keyboardType;

  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final _text = TextEditingController(text: widget.initial);
  String? _problem;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final problem = await widget.save(_text.text);
    if (!mounted) return;
    if (problem == null) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = problem);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.help),
          TextField(
            controller: _text,
            obscureText: widget.secret,
            keyboardType: widget.keyboardType,
            decoration: InputDecoration(labelText: widget.label),
          ),
          if (_problem != null)
            Semantics(
              liveRegion: true,
              child: Text(
                _problem!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
