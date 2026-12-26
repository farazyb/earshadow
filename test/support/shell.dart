import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/app.dart';
import 'package:screenless_shadowing/audio/session_control.dart';
import 'package:screenless_shadowing/engine/session_engine.dart';
import 'package:screenless_shadowing/pack/my_sentences.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/scoring/scoring_settings.dart';
import 'package:screenless_shadowing/ui/app_services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_service.dart';
import 'fakes.dart';

class MemoryKeys implements KeyStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String key) async => value = key;
}

class BrokenKeys implements KeyStore {
  @override
  Future<String?> read() => throw StateError('Keystore unavailable');

  @override
  Future<void> write(String key) => throw StateError('Keystore unavailable');
}

/// Stands in for the launcher: keeps what the screens asked of it and takes
/// whatever status a test gives it.
class FakeSession implements SessionControl {
  @override
  final ValueNotifier<SessionStatus> status = ValueNotifier(
    const NoSession(),
  );

  final calls = <String>[];
  final started = <Pack>[];

  /// Holds [start] back until completed, as audio setup does.
  Completer<void>? startGate;
  Object? startFails;
  String? voiceProblem;

  @override
  Future<void> start(Pack pack) async {
    started.add(pack);
    status.value = SessionRunning(pack);
    await startGate?.future;
    if (startFails != null) {
      status.value = const NoSession();
      throw startFails!;
    }
    if (voiceProblem != null) {
      status.value = SessionRunning(pack, voiceProblem: voiceProblem);
    }
  }

  /// The engine reports [state].
  void report(SessionState state) {
    final running = status.value as SessionRunning;
    status.value = SessionRunning(
      running.pack,
      state: state,
      voiceProblem: running.voiceProblem,
    );
  }

  /// The session ends, by Stop or by voice.
  void end({bool scored = true}) => status.value = SessionEnded(
        (status.value as SessionRunning).pack,
        SessionSummary(
          scored: scored,
          passed: 2,
          practised: 3,
          skipped: 1,
          hardestWord: 'station',
        ),
        const Duration(minutes: 5),
      );

  @override
  Future<void> stop() async {
    calls.add('stop');
    end();
  }

  @override
  Future<void> resume() async => calls.add('resume');

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> repeat() async => calls.add('repeat');

  @override
  Future<void> next() async => calls.add('next');

  @override
  Future<void> back() async => calls.add('back');

  @override
  void dismiss() {
    if (status.value is SessionEnded) status.value = const NoSession();
  }
}

/// The whole app over stand-ins for audio, the phone and the server.
class Shell {
  Shell({
    this.welcomeDone = true,
    this.keys,
    this.microphoneAllowed = true,
    List<Pack>? packs,
    this.packsLoaded,
    this.stored = const {},
  }) : packs = packs ?? [threeSentencePack()];

  final bool welcomeDone;
  KeyStore? keys;
  bool microphoneAllowed;
  final List<Pack> packs;

  /// Holds the pack list back until completed, as a cold start does.
  final Completer<void>? packsLoaded;

  /// What the phone already holds in its preferences.
  final Map<String, Object> stored;
  final session = FakeSession();
  final speaker = InstantSpeaker();
  final previews = <String>[];
  var libraryOpened = 0;
  var movedToBack = 0;
  void Function()? shortcut;

  /// Text shared from another app arrives as these sentences.
  void Function(List<String>)? share;

  /// What the screens asked to have saved, as name and sentences.
  final saved = <(String, List<String>)>[];

  /// Why saving fails, when it does.
  String? saveFails;

  /// Holds [saved] back until completed, as making clips does.
  Completer<void>? saveGate;
  final removed = <String>[];
  late SharedPreferences prefs;

  Future<void> pump(WidgetTester tester, {bool settle = true}) async {
    SharedPreferences.setMockInitialValues({
      if (welcomeDone) 'welcome.done': true,
      ...stored,
    });
    prefs = await SharedPreferences.getInstance();
    final keys = this.keys ??= MemoryKeys();
    await tester.pumpWidget(
      EarshadowApp(
        services: AppServices(
          prefs: prefs,
          loadPacks: () async {
            await packsLoaded?.future;
            return [...packs];
          },
          session: session,
          speaker: speaker,
          loadScoring: () => ScoringSettings.load(prefs, keys),
          preview: (_, sentence) async => previews.add(sentence.id),
          stopPreview: () async {},
          microphone: ({required request}) async => microphoneAllowed,
          earbudsConnected: () async => true,
          moveToBack: () async => movedToBack++,
          openLibrary: () => libraryOpened++,
          openServer: () async {},
          packsChanged: ValueNotifier<int>(0),
          serviceStatus: ValueNotifier<String>(''),
          listenForShortcut: (onStart) => shortcut = onStart,
          listenForSharedSentences: (onShared) => share = onShared,
          saveSentences: (name, sentences, {onClip}) async {
            saved.add((name, sentences));
            await saveGate?.future;
            if (saveFails != null) throw SaveFailed(saveFails!);
          },
          removePack: (pack) async {
            removed.add(pack.id);
            packs.remove(pack);
          },
        ),
      ),
    );
    // A loading indicator never settles.
    settle ? await tester.pumpAndSettle() : await tester.pump();
  }
}

/// Lets Get ready count 3, 2, 1 to its end.
Future<void> countDown(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  await tester.pumpAndSettle();
}
