import '../engine/ports.dart';

/// Lets several parts of the app share one speech engine. flutter_tts drops a
/// line spoken while another is still being said, so lines wait their turn.
class QueuedCueSpeaker implements CueSpeaker {
  QueuedCueSpeaker(this._inner);

  final CueSpeaker _inner;
  Future<void> _tail = Future.value();
  var _generation = 0;
  var _exclusive = false;

  @override
  Future<void> speak(String text, {String? language}) {
    final generation = _generation;
    final turn = _tail.then((_) async {
      // stop() was called while this line waited: it is no longer wanted.
      if (generation != _generation) return;
      await _inner.speak(text, language: language);
    });
    _tail = turn.catchError((Object _) {});
    return turn;
  }

  /// Runs [job], which uses the speech engine itself, in turn with the spoken
  /// lines. [stop] leaves it alone, because Android's stop would also abort a
  /// sound file being written.
  Future<T> exclusive<T>(Future<T> Function() job) {
    final turn = _tail.then((_) async {
      _exclusive = true;
      try {
        return await job();
      } finally {
        _exclusive = false;
      }
    });
    _tail = turn.then((_) {}, onError: (Object _) {});
    return turn;
  }

  @override
  Future<void> stop() async {
    _generation++;
    if (!_exclusive) await _inner.stop();
  }
}
