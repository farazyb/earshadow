// Intent (the owner's words): "Coach commands said by a person are heard in
// time far more often, and the learner can tell when one was not heard". The
// keyword spotter acts at once; other short speech is read by a second
// recogniser; what was noticed and not acted on is reported; one stretch of
// speech gives at most one command; a command never acts late; and the
// learner's try or the app's own voice is never obeyed.
//
// The speech is the recorded human-like voices of the gate's fixtures at their
// own loudness, over hiss as loud as a quiet room's. The recogniser is stood in
// for by texts it really wrote; the spotter by the moment a match is reported.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/voice/command_ear.dart';
import 'package:screenless_shadowing/voice/voice_command.dart';

const _rate = 16000;

Float32List _voice(String file) {
  final bytes = File('test/fixtures/voice/$file').readAsBytesSync();
  final pcm = ByteData.sublistView(bytes, 44);
  return Float32List.fromList([
    for (var i = 0; i + 1 < pcm.lengthInBytes; i += 2)
      pcm.getInt16(i, Endian.little) / 32768,
  ]);
}

/// "Coach back", 1.3 s of speech with a pause after "Coach".
final _command = _voice('coach_back__david_r0.wav');

/// "The coach told me to go back and repeat it next time", 3.2 s unbroken.
final _sentence = _voice('decoy1__david_r-1.wav');

class _Spotter implements PhraseSpotter {
  /// Matches to report, by the number of samples heard.
  final hits = <int, String>{};
  var _heard = 0;

  @override
  String? accept(Float32List samples) {
    final before = _heard;
    _heard += samples.length;
    for (final entry in hits.entries) {
      if (entry.key > before && entry.key <= _heard) return entry.value;
    }
    return null;
  }

  @override
  void restart() {}

  @override
  void close() {}
}

class _Reader implements SpeechReader {
  _Reader(this.texts);

  /// Answered in order, the last one again.
  final List<String> texts;
  final readings = <Float32List>[];

  /// While set, readings wait for it, as on a slow phone.
  Completer<void>? held;

  @override
  Future<String> read(Float32List samples) async {
    readings.add(samples);
    await held?.future;
    return texts.length > 1 ? texts.removeAt(0) : texts.first;
  }

  @override
  void close() {}
}

class _Session implements SessionView {
  @override
  String sentence = 'Four score and seven years ago';
  @override
  bool paused = false;
  @override
  int actions = 0;
}

class _Rig {
  _Rig([List<String> texts = const ['']]) : reader = _Reader([...texts]) {
    ear = CommandEar(
      spotter: spotter,
      reader: reader,
      session: session,
      onCommand: commands.add,
      onMiss: hints.add,
    );
    // Long enough for the room's level to be known.
    quiet(2.5);
  }

  final spotter = _Spotter();
  final _Reader reader;
  final session = _Session();
  late final CommandEar ear;
  final commands = <VoiceCommand>[];

  /// One entry per miss: whether the commands were to be named.
  final hints = <bool>[];
  var heard = 0;
  var _seed = 12345;

  void feed(Float32List samples) {
    heard += samples.length;
    ear.add(samples);
  }

  void quiet(double seconds) => feed(Float32List.fromList([
        for (var i = 0; i < seconds * _rate; i++)
          () {
            _seed = (_seed * 1103515245 + 12345) & 0x7fffffff;
            return (_seed / 0x7fffffff * 2 - 1) * 0.0006;
          }(),
      ]));

  /// Speaks, then stays quiet long enough for the stretch to close.
  Future<void> say(Float32List speech, {double then = 0.8}) async {
    feed(speech);
    quiet(then);
    await ear.idle;
  }
}

void main() {
  test("the spotter's match acts at once and the speech is not read again",
      () async {
    final r = _Rig();
    r.spotter.hits[r.heard + (1.35 * _rate).round()] = 'coach_back';
    r.feed(Float32List.sublistView(_command, 0, (1.4 * _rate).round()));

    expect(r.commands, [VoiceCommand.back], reason: 'before any quiet');
    await r.say(Float32List(0));

    expect(r.commands, [VoiceCommand.back]);
    expect(r.reader.readings, isEmpty);
  });

  test('speech the spotter missed is read, at a standard loudness with a little '
      'quiet around it', () async {
    final r = _Rig(['Coach back']);

    await r.say(_command);

    expect(r.commands, [VoiceCommand.back]);
    final audio = r.reader.readings.single;
    expect(audio.map((v) => v.abs()).reduce(max), closeTo(0.5, 0.001));
    // 1.3 s of speech, 0.3 s before and 0.4 s after.
    expect(audio.length / _rate, closeTo(2.0, 0.15));
  });

  test('a match inside a sentence is turned away and left to the reader',
      () async {
    final r = _Rig(['The coach told me to go back and repeat it next time.']);
    r.spotter.hits[r.heard + 2 * _rate] = 'coach_back';

    await r.say(_sentence);

    expect(r.reader.readings, hasLength(1));
    expect(r.commands, isEmpty);
    expect(r.hints, isEmpty);
  });

  test('speech longer than a command is never read', () async {
    final r = _Rig(['Coach back']);

    r.feed(_sentence.sublist(0, (3.3 * _rate).round()));
    await r.say(_sentence);

    expect(r.reader.readings, isEmpty);
    expect(r.commands, isEmpty);
  });

  test('the wake word alone is asked again, and then a bare command counts',
      () async {
    final r = _Rig(['Couch', 'Stup']);

    await r.say(_command);
    expect(r.hints, [false]);
    r.ear.appSpeaking(true);
    r.quiet(3);
    r.ear.appSpeaking(false);
    // Over 4 s after the miss, but soon after the app finished asking.
    r.quiet(2);
    await r.say(_command);

    expect(r.commands, [VoiceCommand.stop]);
  });

  test('a bare command does not count once the time to answer is over',
      () async {
    final r = _Rig(['Couch', 'Stup']);

    await r.say(_command);
    r.quiet(4.5);
    await r.say(_command);

    expect(r.commands, isEmpty);
    expect(r.hints, [false]);
  });

  test('the second miss in a row asks for the commands to be named', () async {
    final r = _Rig(['Couch']);

    await r.say(_command);
    r.quiet(1);
    await r.say(_command);

    expect(r.hints, [false, true]);
  });

  test('a command said again before it was answered acts once', () async {
    final r = _Rig(['Coach back']);

    await r.say(_command);
    await r.say(_command);

    expect(r.commands, [VoiceCommand.back]);
    expect(r.hints, isEmpty);
  });

  test('the same command said after the answer began acts again', () async {
    final r = _Rig(['Coach back']);

    await r.say(_command);
    r.ear.appSpeaking(true);
    r.ear.appSpeaking(false);
    await r.say(_command);

    expect(r.commands, [VoiceCommand.back, VoiceCommand.back]);
  });

  test('a command read over 2.5 s after it was said does not act', () async {
    final r = _Rig(['Coach back']);
    r.reader.held = Completer<void>();

    r.feed(_command);
    r.quiet(3.5);
    r.reader.held!.complete();
    await r.ear.idle;

    expect(r.commands, isEmpty);
    expect(r.hints, [false]);
  });

  test('a command read after a press does not act', () async {
    final r = _Rig(['Coach back']);
    r.reader.held = Completer<void>();

    r.feed(_command);
    r.quiet(0.8);
    r.session.actions++;
    r.reader.held!.complete();
    await r.ear.idle;

    expect(r.commands, isEmpty);
    expect(r.hints, [false]);
  });

  test("the learner's try is not asked again, though any speech is while paused",
      () async {
    final r = _Rig(['Good morning']);
    r.session.paused = true;
    r.session.sentence = 'Good morning. How are you today?';

    await r.say(_command);
    expect(r.hints, isEmpty);

    r.session.sentence = 'Four score and seven years ago';
    r.quiet(1);
    await r.say(_command);
    expect(r.hints, [false]);
  });

  test("the app's own voice on the loudspeaker is not obeyed", () async {
    for (final loudspeaker in [true, false]) {
      final r = _Rig(['Coach back']);
      r.ear.loudspeaker = loudspeaker;

      r.ear.appSpeaking(true);
      await r.say(_command);
      r.ear.appSpeaking(false);

      // On earbuds the microphone does not hear the app, so it is the learner.
      expect(r.commands, loudspeaker ? isEmpty : [VoiceCommand.back]);
    }
  });

  test('a recorded take that holds a command is told from a try', () async {
    final take = Float32List(_rate + _command.length + _rate)
      ..setRange(_rate, _rate + _command.length, _command);

    expect(await _Rig(['Coach back']).ear.holdsCommand(take, 'Good morning.'),
        isTrue);
    expect(await _Rig(['Good morning']).ear.holdsCommand(take, 'Good morning.'),
        isFalse);
    final long = Float32List.fromList([
      ..._sentence.sublist(0, (3.3 * _rate).round()),
      ..._sentence,
    ]);
    final r = _Rig(['Coach back']);
    expect(await r.ear.holdsCommand(long, 'Good morning.'), isFalse);
    expect(r.reader.readings, isEmpty);
  });
}
