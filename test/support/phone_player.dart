import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

/// Answers a plugin's channel for the length of one test.
void answerChannel(String channel, Object? Function(MethodCall) answer) {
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

/// What just_audio asks of Android's audio focus.
void answerAudioFocus() {
  answerChannel('com.ryanheise.audio_session', (_) => null);
  answerChannel('com.ryanheise.android_audio_manager', (_) => true);
}

/// The phone's audio player under just_audio. A play ends when the test says,
/// when the player is stopped or, with [playsThrough], by itself.
class PhonePlayer extends JustAudioPlatform {
  /// What the file held each time a try was loaded.
  final loaded = <List<int>>[];
  final firstTry = Completer<List<int>>();

  /// Done once something is playing, so that a test can end it.
  final firstPlay = Completer<void>();
  var playsThrough = false;
  var plays = 0;

  /// Holds a load back.
  Completer<void>? loadGate;
  var loadFails = false;

  /// A play that no stop ends: refused audio focus leaves just_audio's play()
  /// pending until its time limit.
  var playOutlivesStop = false;
  PhoneAudio? current;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      current = PhoneAudio(request.id, this);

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

class PhoneAudio extends AudioPlayerPlatform {
  PhoneAudio(super.id, this.phone);

  final PhonePlayer phone;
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
    // The player hears of the end before its play() returns.
    await Future<void>.delayed(const Duration(milliseconds: 50));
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
    final source =
        request.audioSourceMessage as ConcatenatingAudioSourceMessage;
    final uri = (source.children.single as UriAudioSourceMessage).uri;
    if (uri.endsWith('/try.wav')) {
      final take = File.fromUri(Uri.parse(uri)).readAsBytesSync();
      phone.loaded.add(take);
      if (!phone.firstTry.isCompleted) phone.firstTry.complete(take);
    }
    await phone.loadGate?.future;
    if (phone.loadFails) throw PlatformException(code: '0', message: 'no');
    _report(ProcessingStateMessage.ready);
    return LoadResponse(duration: const Duration(seconds: 2));
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    phone.plays++;
    final playing = _playing = Completer<void>();
    if (!phone.firstPlay.isCompleted) phone.firstPlay.complete();
    if (phone.playsThrough) scheduleMicrotask(finish);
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
