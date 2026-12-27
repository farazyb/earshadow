import 'package:material_ui/material_ui.dart';

const appName = 'Earshadow';

ThemeData appTheme(Brightness brightness) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: Colors.indigo,
        brightness: brightness,
      ),
    );

/// The main action of a screen: a tall bar across the bottom, easy to find by
/// touch.
class BigButton extends StatelessWidget {
  const BigButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        // At least 80 high, and taller when a large text size wraps the label.
        constraints: const BoxConstraints(
          minWidth: double.infinity,
          minHeight: 80,
        ),
        child: FilledButton(
          // As the button's text style, so the label keeps the button's colour.
          style: FilledButton.styleFrom(
            textStyle: Theme.of(context).textTheme.titleLarge,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          ),
          onPressed: onPressed,
          child: Text(label, textAlign: TextAlign.center),
        ),
      );
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
        child: Semantics(
          header: true,
          child: Text(
            text,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                ),
          ),
        ),
      );
}

/// A large figure with what it counts beside it.
class CountCard extends StatelessWidget {
  const CountCard({super.key, required this.count, required this.lines});

  final String count;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card.filled(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: MergeSemantics(
          child: Row(
            children: [
              Text(
                count,
                style: theme.textTheme.displayMedium
                    ?.copyWith(color: theme.colorScheme.primary),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in lines)
                      Text(line, style: theme.textTheme.bodyLarge),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
