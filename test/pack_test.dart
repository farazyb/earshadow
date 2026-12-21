// Intent: "Define the sentence-pack format (audio clips plus a manifest with
// sentence text and word timings) and bundle one public-domain sample pack."
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/pack/pack.dart';

const _dir = 'assets/packs/gettysburg';

Map<String, dynamic> _manifest() =>
    jsonDecode(File('$_dir/manifest.json').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  test('bundled sample pack parses and every clip exists', () {
    final pack = Pack.fromJson(_manifest(), const PackLocation.asset(_dir));

    expect(pack.id, 'gettysburg-sample');
    expect(pack.sentences, hasLength(9));
    expect(pack.sentences.first.text, 'Four score and seven years ago our fathers brought forth on this continent a new nation conceived in liberty and dedicated to the proposition that all men are created equal.');
    for (final s in pack.sentences) {
      expect(File('$_dir/${s.audio}').existsSync(), isTrue, reason: s.audio);
      expect(s.words, isNotEmpty);
    }
    expect(pack.sentences.first.words.first.text, 'Four');
  });

  test('rejects a manifest of another format', () {
    final m = _manifest()..['format'] = 'other/9';
    expect(
      () => Pack.fromJson(m, const PackLocation.asset(_dir)),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects a clip path that leaves the pack folder', () {
    final m = _manifest();
    (m['sentences'] as List)[0]['audio'] = '../secret.wav';
    expect(
      () => Pack.fromJson(m, const PackLocation.asset(_dir)),
      throwsA(isA<FormatException>().having(
          (e) => e.message, 'message', contains('inside the pack folder'))),
    );
  });

  test('rejects overlapping word timings', () {
    final m = _manifest();
    final words = (m['sentences'] as List)[0]['words'] as List;
    words[1]['startMs'] = 0;
    expect(
      () => Pack.fromJson(m, const PackLocation.asset(_dir)),
      throwsA(isA<FormatException>()
          .having((e) => e.message, 'message', contains('words[1]'))),
    );
  });

  test('rejects duplicate sentence ids', () {
    final m = _manifest();
    (m['sentences'] as List)[1]['id'] = 's001';
    expect(
      () => Pack.fromJson(m, const PackLocation.asset(_dir)),
      throwsA(isA<FormatException>()),
    );
  });
}
