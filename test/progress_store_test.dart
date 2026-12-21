// Intent: "saves progress on the phone".
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/audio/adapters.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('progress and last pack survive a new store over the same storage',
      () async {
    SharedPreferences.setMockInitialValues({});
    final first = PrefsProgressStore(await SharedPreferences.getInstance());
    await first.saveIndex('gettysburg-sample', 4);
    await first.saveLastPackId('gettysburg-sample');

    final second = PrefsProgressStore(await SharedPreferences.getInstance());
    expect(await second.loadIndex('gettysburg-sample'), 4);
    expect(await second.loadIndex('other'), isNull);
    expect(await second.loadLastPackId(), 'gettysburg-sample');
  });
}
