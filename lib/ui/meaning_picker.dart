import 'package:material_ui/material_ui.dart';

import '../meaning/meaning_models.dart';
import '../meaning/meaning_settings.dart';

const _none = 'No meanings';

/// The language new sentences are explained in, and where its download stands.
class MeaningLanguageTile extends StatefulWidget {
  const MeaningLanguageTile({
    super.key,
    required this.settings,
    required this.models,
  });

  final MeaningSettings settings;
  final MeaningModels models;

  @override
  State<MeaningLanguageTile> createState() => _MeaningLanguageTileState();
}

class _MeaningLanguageTileState extends State<MeaningLanguageTile> {
  bool? _voice;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  /// Starts a download that is still owed and looks for a voice.
  Future<void> _prepare() async {
    final language = widget.settings.language;
    _voice = null;
    if (language == null) return;
    widget.models.want(language);
    final voice = await widget.models.hasVoice(language);
    if (mounted && widget.settings.language == language) {
      setState(() => _voice = voice);
    }
  }

  String _status(String language) => [
    switch (widget.models.state(language)) {
      ModelState.unknown => null,
      ModelState.downloading => 'Downloading about 30 MB. It waits for Wi-Fi.',
      ModelState.ready => 'Ready to use, also without a connection.',
      ModelState.missing => 'The download failed. Tap to try again.',
    },
    if (_voice == false)
      'This phone has no voice for it, so meanings are only on the screen.',
  ].nonNulls.join(' ');

  Future<void> _choose() async {
    final current = widget.settings.language;
    final chosen = await showDialog<({String? language})>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Say the meaning in'),
        children: [
          for (final (code, name) in <(String?, String)>[
            (null, _none),
            for (final e in meaningLanguages.entries) (e.key, e.value),
          ])
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(name),
              selected: code == current,
              trailing: code == current ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(context).pop((language: code)),
            ),
        ],
      ),
    );
    if (chosen == null) return;
    await widget.settings.setLanguage(chosen.language);
    if (!mounted) return;
    setState(() {});
    await _prepare();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.models,
    builder: (context, _) {
      final language = widget.settings.language;
      final status = language == null
          ? 'A new sentence can be explained in your language.'
          : _status(language);
      return ListTile(
        title: const Text('Say the meaning in'),
        subtitle: Text(
          language == null
              ? '$_none. $status'
              : '${meaningLanguages[language]}. $status'.trim(),
        ),
        onTap: _choose,
      );
    },
  );
}
