// Intent: review finding on the processing-service work: the app's two speakers
// collided, because flutter_tts drops a line spoken while another is still
// being said. Lines from the service and the session must be said one after
// the other.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/audio/queued_speaker.dart';
import 'package:screenless_shadowing/engine/ports.dart';

/// Like flutter_tts: a line started while another is being said is dropped.
class _DroppingSpeaker implements CueSpeaker {
  final said = <String>[];
  final _finish = <Completer<void>>[];
  var speaking = false;

  @override
  Future<void> speak(String text, {String? language}) async {
    if (speaking) return;
    speaking = true;
    said.add(text);
    final c = Completer<void>();
    _finish.add(c);
    await c.future;
    speaking = false;
  }

  void finishCurrent() => _finish.removeAt(0).complete();

  @override
  Future<void> stop() async {
    speaking = false;
    for (final c in _finish) {
      c.complete();
    }
    _finish.clear();
  }
}

void main() {
  test('a line spoken during another waits and is then said in full', () async {
    final inner = _DroppingSpeaker();
    final speaker = QueuedCueSpeaker(inner);

    final first = speaker.speak('Processing has started.');
    final second = speaker.speak('Segment one.');
    await Future<void>.delayed(Duration.zero);
    expect(inner.said, ['Processing has started.']);

    inner.finishCurrent();
    await first;
    await Future<void>.delayed(Duration.zero);
    expect(inner.said, ['Processing has started.', 'Segment one.']);
    inner.finishCurrent();
    await second;
  });

  test('stop drops lines still waiting', () async {
    final inner = _DroppingSpeaker();
    final speaker = QueuedCueSpeaker(inner);

    final first = speaker.speak('one');
    final second = speaker.speak('two');
    await Future<void>.delayed(Duration.zero);
    await speaker.stop();
    await first;
    await second;

    expect(inner.said, ['one']);
  });

  // Intent (approved plan, "My sentences"): the voice writes clips with the
  // engine that speaks the cues, and Android's stop would abort the file.
  test('stop leaves a clip being written alone, and lines wait for it',
      () async {
    final inner = _DroppingSpeaker();
    final speaker = QueuedCueSpeaker(inner);
    final written = Completer<String>();
    final job = speaker.exclusive(() {
      inner.speaking = true;
      return written.future.whenComplete(() => inner.speaking = false);
    });
    await Future<void>.delayed(Duration.zero);

    await speaker.stop();
    final line = speaker.speak('Ready.');
    await Future<void>.delayed(Duration.zero);
    // Still busy: the engine was not stopped under the file.
    expect(inner.speaking, isTrue);
    expect(inner.said, isEmpty);

    written.complete('done');
    expect(await job, 'done');
    await Future<void>.delayed(Duration.zero);
    expect(inner.said, ['Ready.']);
    inner.finishCurrent();
    await line;
  });
}
