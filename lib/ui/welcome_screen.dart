import 'package:material_ui/material_ui.dart';

import '../meaning/meaning_models.dart';
import '../meaning/meaning_settings.dart';
import '../scoring/scoring_settings.dart';
import 'common.dart';
import 'meaning_picker.dart';
import 'settings_screen.dart';

/// First launch: allow the microphone, choose the language for meanings and
/// how to practise. No key is needed to finish.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({
    super.key,
    required this.microphone,
    required this.scoring,
    required this.meaning,
    required this.models,
    required this.onFinish,
  });

  final Future<bool> Function({required bool request}) microphone;

  /// Null while the saved settings are being read.
  final ScoringSettings? scoring;
  final MeaningSettings meaning;
  final MeaningModels models;
  final VoidCallback onFinish;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen>
    with WidgetsBindingObserver {
  bool _allowed = false;
  bool _refused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check(request: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // The permission may have been given in the phone's settings meanwhile.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check(request: false);
  }

  Future<void> _check({required bool request}) async {
    final allowed = await widget.microphone(request: request);
    if (!mounted) return;
    setState(() {
      _allowed = allowed;
      _refused = !allowed && (request || _refused);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scoring = widget.scoring;
    return Scaffold(
      appBar: AppBar(title: const Text('Welcome to $appName')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                children: [
                  const SectionHeading('1. Microphone'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'The app listens only while a session runs.',
                        ),
                        const SizedBox(height: 8),
                        if (_allowed)
                          const Text('Microphone allowed')
                        else
                          FilledButton.tonal(
                            onPressed: () => _check(request: true),
                            child: const Text('Allow the microphone'),
                          ),
                        if (_refused)
                          Semantics(
                            liveRegion: true,
                            child: const Text(
                              'Not allowed. Allow the microphone for this app '
                              'in the phone settings, then come back.',
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SectionHeading('2. Meaning in your language'),
                  MeaningLanguageTile(
                    settings: widget.meaning,
                    models: widget.models,
                  ),
                  if (scoring != null) ...[
                    const SectionHeading('3. How you practise'),
                    PracticeModePicker(
                      mode: scoring.mode,
                      onChanged: (mode) async {
                        await scoring.setMode(mode);
                        if (mounted) setState(() {});
                      },
                    ),
                    if (scoring.mode == PracticeMode.scored && !scoring.hasKey)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Text(
                          'Add the key later in Settings. Until then the '
                          'sentence just repeats.',
                        ),
                      ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: BigButton(
                label: 'Finish',
                onPressed: _allowed ? widget.onFinish : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
