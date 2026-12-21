import 'dart:async';

enum PressCommand { repeat, next, back }

/// Turns a burst of earbud button presses into one command: one press repeats,
/// two go to the next sentence, three or more go back. The burst ends when no
/// press arrives within [window].
class MultiPressDetector {
  MultiPressDetector({
    required this.onCommand,
    this.window = const Duration(milliseconds: 450),
  });

  final void Function(PressCommand) onCommand;
  final Duration window;

  int _count = 0;
  Timer? _timer;

  void press() {
    _count++;
    _timer?.cancel();
    _timer = Timer(window, _fire);
  }

  void _fire() {
    final count = _count;
    _count = 0;
    _timer = null;
    onCommand(switch (count) {
      1 => PressCommand.repeat,
      2 => PressCommand.next,
      _ => PressCommand.back,
    });
  }

  void dispose() => _timer?.cancel();
}
