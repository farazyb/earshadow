// Intent (the task "Play your own try back to you"): "the voice listener must
// not act on commands heard in the played-back try". The listener runs the
// app's keyword model over recorded speech: deaf, it makes no command, and
// nothing heard before it hears again finishes a phrase afterwards.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:screenless_shadowing/audio/app_voice.dart';
import 'package:screenless_shadowing/audio/voice_listener.dart';
import 'package:screenless_shadowing/engine/ports.dart';
import 'package:screenless_shadowing/voice/voice_command.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

class _Folders extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Folders(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

/// The phone's microphone, fed by the test.
class _Mic {
  _Mic() {
    const channel = MethodChannel('com.llfbandit.record/messages');
    _messenger.setMockMethodCallHandler(channel, (call) async {
      final id = (call.arguments as Map)['recorderId'] as String;
      switch (call.method) {
        case 'create':
          _messenger.setMockStreamHandler(
            EventChannel('com.llfbandit.record/events/$id'),
            MockStreamHandler.inline(onListen: (_, _) {}),
          );
          _messenger.setMockStreamHandler(
            EventChannel('com.llfbandit.record/eventsRecord/$id'),
            MockStreamHandler.inline(onListen: (_, sink) => _sink = sink),
          );
        case 'hasPermission':
          return true;
        case 'isRecording':
          return false;
      }
      return null;
    });
    addTearDown(() => _messenger.setMockMethodCallHandler(channel, null));
  }

  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  MockStreamHandlerEventSink? _sink;

  /// Delivers 16 kHz 16-bit samples in the tenths of a second they arrive in.
  Future<void> hear(Uint8List pcm) async {
    for (var at = 0; at < pcm.length; at += 3200) {
      final end = at + 3200 < pcm.length ? at + 3200 : pcm.length;
      _sink!.success(Uint8List.sublistView(pcm, at, end));
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// A session on a sentence that shares no words with the commands.
class _Session implements SessionView {
  @override
  String get sentence => 'The shop closes at six.';
  @override
  bool get paused => false;
  @override
  int get actions => 0;
}

/// The folder of the speech library for the computer the test runs on.
String _libraryFolder() {
  final system = Platform.operatingSystem;
  final config = File('.dart_tool/package_config.json').absolute;
  final packages = jsonDecode(config.readAsStringSync())['packages'] as List;
  final root = packages.singleWhere(
    (p) => p['name'] == 'sherpa_onnx_$system',
  )['rootUri'] as String;
  final folder = system == 'macos' ? 'macos' : '$system/x64';
  return Directory.fromUri(config.uri.resolve('$root/$folder/')).path;
}

/// "Coach, how am I doing", a recorded voice, without its WAV header.
final _phrase = Uint8List.sublistView(
  File('test/fixtures/voice/coach_how_am_i_doing__zira_r2.wav')
      .readAsBytesSync(),
  44,
);

final _second = Uint8List(32000);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Mic mic;
  late SherpaCommandListener listener;
  late List<VoiceCommand> heard;
  late int half;

  // A test run has no app bundle to load the library from by name; loaded once
  // by its full path, the listener's own load by name finds it.
  setUpAll(() => sherpa.initBindings(_libraryFolder()));

  setUp(() async {
    final dir = Directory.systemTemp.createTempSync('voice');
    addTearDown(() => dir.deleteSync(recursive: true));
    PathProviderPlatform.instance = _Folders(dir.path);
    mic = _Mic();
    listener = SherpaCommandListener(session: _Session(), appVoice: AppVoice());
    await listener.start();
    heard = [];
    listener.commands.listen(heard.add);
    addTearDown(listener.stop);
    half = _phrase.length ~/ 2 & ~1;
  });

  test('a command said to a deaf listener does nothing, then or later, and '
      'the next one said to it again is heard', () async {
    await mic.hear(_second);
    listener.deaf = true;
    await mic.hear(_phrase);
    await mic.hear(_second);
    listener.deaf = false;
    await mic.hear(_second);
    expect(heard, isEmpty);

    await mic.hear(_phrase);
    await mic.hear(_second);
    expect(heard, [VoiceCommand.howAmIDoing]);
  });

  test('a phrase begun before the deafness is not finished after it', () async {
    await mic.hear(_second);
    await mic.hear(Uint8List.sublistView(_phrase, 0, half));
    listener.deaf = true;
    listener.deaf = false;
    await mic.hear(Uint8List.sublistView(_phrase, half));
    await mic.hear(_second);

    expect(heard, isEmpty);
  });
}
