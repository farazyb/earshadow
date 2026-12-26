import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio/session_control.dart';
import '../pack/my_sentences.dart';
import 'app_services.dart';
import 'common.dart';

/// A name and one sentence per line, saved as a pack in the phone's voice.
class AddSentencesScreen extends StatefulWidget {
  const AddSentencesScreen({
    super.key,
    required this.services,
    this.sentences = const [],
  });

  final AppServices services;

  /// Filled in at the start, as for text shared from another app.
  final List<String> sentences;

  @override
  State<AddSentencesScreen> createState() => _AddSentencesScreenState();
}

class _AddSentencesScreenState extends State<AddSentencesScreen> {
  final _name = TextEditingController();
  late final _text = TextEditingController(text: widget.sentences.join('\n'));
  bool _listening = false;

  /// How many clips are made, while saving.
  int? _made;
  String? _failed;

  @override
  void dispose() {
    if (_listening) unawaited(widget.services.speaker.stop());
    _name.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _listen(String sentence) async {
    setState(() => _listening = true);
    try {
      final session = widget.services.session;
      // A share can open this screen over a running session.
      if (session.status.value is SessionRunning) await session.pause();
      await widget.services.speaker.speak(sentence);
    } on Object {
      if (mounted) {
        setState(() => _failed = "The phone's voice could not play it.");
      }
    } finally {
      if (mounted) setState(() => _listening = false);
    }
  }

  Future<void> _save(List<String> sentences) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _made = 0;
      _failed = null;
    });
    final name = _name.text.trim();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.services.saveSentences(
        name,
        sentences,
        onClip: (made) {
          if (mounted) setState(() => _made = made);
        },
      );
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Saved $name to Packs.')));
      // Not maybePop, which the block on leaving while saving would refuse.
      Navigator.of(context).pop();
    } on SaveFailed catch (e) {
      if (mounted) {
        setState(() {
          _made = null;
          _failed = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final saving = _made != null;
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Add my sentences')),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: Listenable.merge([_name, _text]),
            builder: (context, _) => _form(context, sentenceLines(_text.text)),
          ),
        ),
      ),
    );
  }

  Widget _form(BuildContext context, List<String> sentences) {
    final theme = Theme.of(context);
    final made = _made;
    final saving = made != null;
    final long = [
      for (var i = 0; i < sentences.length; i++)
        if (wordCount(sentences[i]) > longSentenceWords) i,
    ];
    final ready = _name.text.trim().isNotEmpty && sentences.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextField(
                controller: _name,
                enabled: !saving,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _text,
                enabled: !saving,
                minLines: 6,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'One sentence per line',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                sentences.isEmpty
                    ? "The phone's voice will read them. You can also share "
                        'text here from another app.'
                    : '${sentences.length} '
                        '${sentences.length == 1 ? 'sentence' : 'sentences'}. '
                        "The phone's voice will read them.",
              ),
              for (final i in long)
                Card.filled(
                  // Flush with the fields above.
                  margin: const EdgeInsets.only(top: 8),
                  color: theme.colorScheme.tertiaryContainer,
                  child: ListTile(
                    textColor: theme.colorScheme.onTertiaryContainer,
                    title: Text(
                      'Sentence ${i + 1} is long: '
                      '${wordCount(sentences[i])} words',
                    ),
                    subtitle: Text(
                      sentences[i],
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                ),
                onPressed: sentences.isEmpty || saving || _listening
                    ? null
                    : () => _listen(sentences.first),
                icon: const Icon(Icons.volume_up_outlined),
                label: const Text('Listen to the first'),
              ),
            ],
          ),
        ),
        if (saving || _failed != null || !ready)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Semantics(
              liveRegion: true,
              child: Text(
                saving
                    ? 'Making the voice: $made of ${sentences.length} done.'
                    : _failed ?? 'Give a name and a sentence to save.',
                style: _failed == null
                    ? null
                    : TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: BigButton(
            label: saving ? 'Saving' : 'Save as a pack',
            onPressed: ready && !saving ? () => _save(sentences) : null,
          ),
        ),
      ],
    );
  }
}
