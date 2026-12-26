// Intent (the task "Play your own try back to you"): the last try "is held in
// memory, or in one cache file deleted right after playing", and "a command
// during playback stops it at once". The app's clip player runs over a
// stand-in for the phone's audio player and a real folder.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:screenless_shadowing/audio/adapters.dart';

/// The phone's audio player. A play ends when the test says, or when the
/// player is stopped.
class _Phone extends JustAudioPlatform {
  /// What the file held each time one was loaded.
  final loaded = <List<int>>[];
  var plays = 0;

  /// Holds a load back.
  Completer<void>? loadGate;
  var loadFails = false;

  /// A play that no stop ends: refused audio focus leaves just_audio's play()
  /// pending until its time limit.
  var playOutlivesStop = false;
  _Player? current;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      current = _Player(request.id, this);

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async {
    if (!playOutlivesStop) current?.stopped();
    return DisposePlayerResponse();
  }

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async => DisposeAllPlayersResponse();
}

class _Player extends AudioPlayerPlatform {
  _Player(super.id, this.phone);

  final _Phone phone;
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  Completer<void>? _playing;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  void _report(ProcessingStateMessage state) => _events.add(
    PlaybackEventMessage(
      processingState: state,
      updateTime: DateTime.now(),
      updatePosition: Duration.zero,
      bufferedPosition: Duration.zero,
      duration: const Duration(seconds: 2),
      icyMetadata: null,
      currentIndex: 0,
      androidAudioSessionId: null,
    ),
  );

  Future<void> finish() async {
    _report(ProcessingStateMessage.completed);
    await _settle();
    stopped();
  }

  /// Playback ends where it is, as when the earbuds are unplugged.
  void stopped() {
    final playing = _playing;
    _playing = null;
    playing?.complete();
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    final source = request.audioSourceMessage as ConcatenatingAudioSourceMessage;
    final uri = (source.children.single as UriAudioSourceMessage).uri;
    phone.loaded.add(File.fromUri(Uri.parse(uri)).readAsBytesSync());
    await phone.loadGate?.future;
    if (phone.loadFails) throw PlatformException(code: '0', message: 'no');
    _report(ProcessingStateMessage.ready);
    return LoadResponse(duration: const Duration(seconds: 2));
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    phone.plays++;
    final playing = _playing = Completer<void>();
    await playing.future;
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    stopped();
    return PauseResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();

  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest request,
  ) async => SetShuffleOrderResponse();

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
  setAutomaticallyWaitsToMinimizeStalling(
    SetAutomaticallyWaitsToMinimizeStallingRequest request,
  ) async => SetAutomaticallyWaitsToMinimizeStallingResponse();

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    SetAndroidAudioAttributesRequest request,
  ) async => SetAndroidAudioAttributesResponse();

  @override
  Future<SeekResponse> seek(SeekRequest request) async => SeekResponse();
}

/// Lets the player's own streams and the folder catch up.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

void _quiet(String channel, Object? Function(MethodCall) answer) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    MethodChannel(channel),
    (call) async => answer(call),
  );
  addTearDown(
    () => messenger.setMockMethodCallHandler(MethodChannel(channel), null),
  );
}

/// A voice saying "Coach, back", recorded as a take is.
final _take = File(
  'test/fixtures/voice/coach_back__david_r0.wav',
).readAsBytesSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Phone phone;
  late Directory dir;
  late JustAudioClipPlayer player;

  List<String> files() => [for (final f in dir.listSync()) f.path];

  setUp(() {
    // What the player asks of Android's audio focus.
    _quiet('com.ryanheise.audio_session', (_) => null);
    _quiet('com.ryanheise.android_audio_manager', (_) => true);
    phone = _Phone();
    JustAudioPlatform.instance = phone;
    dir = Directory.systemTemp.createTempSync('try');
    addTearDown(() => dir.deleteSync(recursive: true));
    player = JustAudioClipPlayer(tempDir: dir);
  });

  test('the take plays to its end and no file of it is left', () async {
    final playing = player.playRecording(_take);
    await _settle();
    expect(phone.loaded, [_take]);
    expect(files(), hasLength(1));

    await phone.current!.finish();

    expect(await playing, isTrue);
    expect(files(), isEmpty);
  });

  test('stop ends the playback and deletes the take at once', () async {
    final playing = player.playRecording(_take);
    await _settle();

    await player.stop();

    expect(files(), isEmpty);
    // Well inside the playback's time limit, which would end it regardless.
    expect(await playing.timeout(const Duration(seconds: 1)), isFalse);
  });

  test('a stop before the take is on disk keeps it from being played', () async {
    final playing = player.playRecording(_take);

    await player.stop();

    expect(await playing, isFalse);
    await _settle();
    expect(phone.loaded, isEmpty);
    expect(phone.plays, 0);
    expect(files(), isEmpty);
  });

  test('stop deletes the take even when the playback does not end', () async {
    phone.playOutlivesStop = true;
    final playing = player.playRecording(_take);
    await _settle();
    expect(files(), hasLength(1));

    await player.stop();

    expect(files(), isEmpty);
    expect(await playing, isFalse);
  });

  test('a stop while the take is loading keeps it from being played', () async {
    phone.loadGate = Completer<void>();
    final playing = player.playRecording(_take);
    await _settle();

    await player.stop();
    phone.loadGate!.complete();

    expect(await playing, isFalse);
    await _settle();
    expect(phone.plays, 0);
    expect(files(), isEmpty);
  });

  test('a playback cut short says so and leaves no file', () async {
    final playing = player.playRecording(_take);
    await _settle();

    phone.current!.stopped();

    expect(await playing, isFalse);
    expect(files(), isEmpty);
  });

  test('a take that cannot be loaded throws and leaves no file', () async {
    phone.loadFails = true;

    await expectLater(player.playRecording(_take), throwsA(anything));

    expect(files(), isEmpty);
  });

  test('a start after the app died mid-turn deletes the voice it left', () async {
    var recording = false;
    _quiet('com.llfbandit.record/messages', (call) {
      final args = call.arguments as Map;
      switch (call.method) {
        case 'create':
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockStreamHandler(
            EventChannel('com.llfbandit.record/events/${args['recorderId']}'),
            MockStreamHandler.inline(onListen: (_, _) {}),
          );
        case 'start':
          File(args['path'] as String).writeAsBytesSync(_take);
          recording = true;
        case 'isRecording':
          return recording;
      }
      return null;
    });
    // Neither ends: the process is gone before either could.
    await MicAttemptRecorder(tempDir: dir).start();
    phone.loadGate = Completer<void>();
    unawaited(player.playRecording(_take));
    await _settle();
    expect(files(), hasLength(2));

    await forgetLeftTries(dir);

    expect(files(), isEmpty);
  });
}
