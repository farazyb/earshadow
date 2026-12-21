// Intent: "one press repeat, two next, three back" by earbud button presses.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/multi_press.dart';

void main() {
  test('one, two and three presses map to repeat, next and back', () {
    fakeAsync((async) {
      final got = <PressCommand>[];
      final d = MultiPressDetector(onCommand: got.add);

      d.press();
      async.elapse(const Duration(seconds: 1));
      d.press();
      async.elapse(const Duration(milliseconds: 200));
      d.press();
      async.elapse(const Duration(seconds: 1));
      for (var i = 0; i < 3; i++) {
        d.press();
        async.elapse(const Duration(milliseconds: 150));
      }
      async.elapse(const Duration(seconds: 1));

      expect(got, [PressCommand.repeat, PressCommand.next, PressCommand.back]);
    });
  });

  test('nothing fires until the burst window passes', () {
    fakeAsync((async) {
      final got = <PressCommand>[];
      final d = MultiPressDetector(onCommand: got.add);
      d.press();
      async.elapse(const Duration(milliseconds: 400));
      expect(got, isEmpty);
      async.elapse(const Duration(milliseconds: 100));
      expect(got, [PressCommand.repeat]);
    });
  });
}
