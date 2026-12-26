import '../engine/ports.dart';

/// Lets several parts of the app share one speech engine. flutter_tts drops a
/// line spoken while another is still being said, so lines wait their turn.
class QueuedCueSpeaker implements CueSpeaker {
  QueuedCueSpeaker(this._inner);

  final CueSpeaker _inner;
  Future<void> _tail = Future.value();
  var _generation = 0;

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

  @override
  Future<void> stop() async {
    _generation++;
    await _inner.stop();
  }
}
