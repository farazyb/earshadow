import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../engine/ports.dart';
import 'common.dart';

/// The pause between Start and the session: says whether earbuds are
/// connected, counts 3, 2, 1 aloud, then begins.
class ReadyScreen extends StatefulWidget {
  const ReadyScreen({
    super.key,
    required this.speaker,
    required this.earbudsConnected,
    required this.onBegin,
    required this.onCancel,
  });

  final CueSpeaker speaker;
  final Future<bool?> Function() earbudsConnected;
  final VoidCallback onBegin;
  final VoidCallback onCancel;

  @override
  State<ReadyScreen> createState() => _ReadyScreenState();
}

class _ReadyScreenState extends State<ReadyScreen> {
  bool? _earbuds;
  int _count = 3;

  /// Set once Start now, Cancel or the end of the count has decided.
  bool _done = false;

  /// Cancelled with the screen, so no tick outlives it.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    unawaited(_countDown());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _second() {
    final over = Completer<void>();
    _tick = Timer(const Duration(seconds: 1), over.complete);
    return over.future;
  }

  Future<void> _countDown() async {
    // A result still being read out would delay the count.
    await widget.speaker.stop();
    final earbuds = await widget.earbudsConnected();
    if (!mounted || _done) return;
    setState(() => _earbuds = earbuds);
    if (earbuds != null) {
      await widget.speaker.speak(
        earbuds ? 'Earbuds connected.' : 'No earbuds connected.',
      );
    }
    for (var n = 3; n >= 1; n--) {
      if (!mounted || _done) return;
      setState(() => _count = n);
      await Future.wait([
        widget.speaker.speak('$n'),
        _second(),
      ]);
    }
    if (mounted) _finish(widget.onBegin);
  }

  void _finish(VoidCallback then) {
    if (_done) return;
    _done = true;
    unawaited(widget.speaker.stop());
    then();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finish(widget.onCancel);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Get ready')),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          // Not a live region: the count is already spoken.
                          Text(
                            '$_count',
                            style: theme.textTheme.displayLarge?.copyWith(
                              fontSize: 96,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          if (_earbuds != null)
                            Text(
                              _earbuds!
                                  ? 'Earbuds connected'
                                  : 'No earbuds connected',
                              style: theme.textTheme.titleLarge,
                            ),
                          const SizedBox(height: 8),
                          const Text(
                            'You can turn the screen off once it starts.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                BigButton(
                  label: 'Start now',
                  onPressed: () => _finish(widget.onBegin),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 80,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      textStyle: theme.textTheme.titleLarge,
                    ),
                    onPressed: () => _finish(widget.onCancel),
                    child: const Text('Cancel'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
