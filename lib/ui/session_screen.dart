import 'package:material_ui/material_ui.dart';

import '../audio/session_control.dart';
import '../engine/session_engine.dart';
import '../meaning/meaning_settings.dart';
import 'common.dart';

/// The one word for what the session is doing.
String phaseWord(SessionState? state) => switch (state?.phase) {
      null => 'Starting',
      SessionPhase.meaning => 'Meaning',
      SessionPhase.listen => 'Listen',
      SessionPhase.yourTurn => 'Your turn',
      SessionPhase.checking => 'Checking',
      SessionPhase.score => '${state!.result!.score}',
      SessionPhase.youSaid => 'You said',
      SessionPhase.paused => 'Paused',
    };

String _phaseDetail(SessionState? state) => switch (state?.phase) {
      null => 'One moment',
      SessionPhase.meaning => 'In your language',
      SessionPhase.listen => state!.slow ? 'Slowly' : 'Normal speed',
      SessionPhase.yourTurn =>
        state!.warmUp ? 'Warm-up, no score' : 'Say the sentence',
      SessionPhase.checking => 'One moment',
      SessionPhase.score => state!.result!.passed
          ? 'Passed'
          : state.result!.unclearWord != null
              ? '“${state.result!.unclearWord}” was unclear'
              : 'Not passed yet',
      SessionPhase.youSaid => 'Your own try',
      SessionPhase.paused => state!.finished
          ? 'That was the last sentence'
          : 'Press Resume, or your earbud once',
    };

/// The running session.
///
/// Nothing here may be a live region: TalkBack would speak into a recording.
class SessionScreen extends StatelessWidget {
  const SessionScreen({
    super.key,
    required this.running,
    required this.control,
    required this.onLeave,
    this.meaningLanguage,
  });

  /// The language of [SessionState.meaning].
  final String? meaningLanguage;

  final SessionRunning running;
  final SessionControl control;

  /// The back gesture, which must not end the session.
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final state = running.state;
    // A score belongs to the sentence it marked, which after a pass is behind.
    final index = state?.result?.index ?? state?.index;
    final item = state?.result?.item ?? state?.item;
    final left = state?.timeLeft;
    final paused = state?.phase == SessionPhase.paused;
    final (background, foreground) = switch (state?.phase) {
      SessionPhase.yourTurn ||
      SessionPhase.youSaid => (colors.primary, colors.onPrimary),
      SessionPhase.score => (
          colors.tertiaryContainer,
          colors.onTertiaryContainer,
        ),
      SessionPhase.paused => (
          colors.surfaceContainerHighest,
          colors.onSurface,
        ),
      _ => (colors.primaryContainer, colors.onPrimaryContainer),
    };
    Widget button(String label, VoidCallback onPressed) => Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: SizedBox(
              height: 72,
              child: FilledButton.tonal(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                ),
                onPressed: onPressed,
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
              ),
            ),
          ),
        );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onLeave();
      },
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ListView(
                    children: [
                      if (left == null)
                        Text(
                          index == null || item == null
                              ? running.pack?.title ?? 'Today'
                              : 'Sentence ${index + 1} of '
                                  '${item.pack.sentences.length}, '
                                  '${item.pack.title}',
                          style: theme.textTheme.bodyMedium,
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                // After a pass the score is still shown, and
                                // the new-or-not word is the next sentence's.
                                'Sentence ${index! + 1}'
                                '${index != state!.index
                                    ? ''
                                    : state.isNew
                                    ? ', new'
                                    : ', back again'}',
                                style: theme.textTheme.bodyMedium,
                              ),
                            ),
                            Text(
                              '${minutesLeft(left)} min left',
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      const SizedBox(height: 12),
                      Container(
                        constraints: const BoxConstraints(minHeight: 160),
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: background,
                          borderRadius: BorderRadius.circular(28),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              phaseWord(state),
                              textAlign: TextAlign.center,
                              semanticsLabel:
                                  state?.phase == SessionPhase.score
                                      ? 'Score ${state!.result!.score}'
                                      : null,
                              style: theme.textTheme.displayMedium
                                  ?.copyWith(color: foreground),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _phaseDetail(state),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyLarge
                                  ?.copyWith(color: foreground),
                            ),
                          ],
                        ),
                      ),
                      if (item != null) ...[
                        const SizedBox(height: 24),
                        Text(
                          item.sentence.text,
                          style: theme.textTheme.headlineSmall,
                        ),
                      ],
                      if (state?.meaning != null && meaningLanguage != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: SizedBox(
                            width: double.infinity,
                            // With its language, so that TalkBack reads it in
                            // that language's voice.
                            child: Text.rich(
                              TextSpan(
                                text: state!.meaning,
                                locale: Locale(meaningLanguage!),
                              ),
                              textDirection: isRightToLeft(meaningLanguage!)
                                  ? TextDirection.rtl
                                  : TextDirection.ltr,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      if (state?.scoringOff != null) ...[
                        const SizedBox(height: 16),
                        Text(
                          state!.scoringOff!,
                          style: TextStyle(color: colors.error),
                        ),
                      ],
                      if (running.voiceProblem != null) ...[
                        const SizedBox(height: 16),
                        Text(
                          running.voiceProblem!,
                          style: TextStyle(color: colors.error),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    button('Back', control.back),
                    button('Repeat', control.repeat),
                    button(
                      paused ? 'Resume' : 'Pause',
                      paused ? control.resume : control.pause,
                    ),
                    button('Next', control.next),
                  ],
                ),
                const SizedBox(height: 12),
                BigButton(label: 'Stop', onPressed: control.stop),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
