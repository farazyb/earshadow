import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:quick_actions/quick_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'audio/adapters.dart';
import 'audio/device.dart';
import 'audio/session_launcher.dart';
import 'pack/my_sentences.dart';
import 'pack/pack.dart';
import 'pack/pack_repository.dart';
import 'review/history.dart';
import 'scoring/scoring_settings.dart';
import 'service/service_client.dart';
import 'service/service_controller.dart';
import 'service/service_settings.dart';
import 'service/share_receiver.dart';
import 'ui/app_services.dart';
import 'ui/library_screen.dart';
import 'ui/server_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(forgetLeftTries());
  final prefs = await SharedPreferences.getInstance();
  final navigator = GlobalKey<NavigatorState>();
  final launcher = SessionLauncher.instance;
  final speaker = launcher.speaker;
  final settings = ServiceSettings(prefs);
  final status = ValueNotifier<String>('');
  final packsChanged = ValueNotifier<int>(0);
  final device = Device();

  Future<Directory> packsRoot() async {
    final base = await getExternalStorageDirectory();
    return Directory('${base!.path}/packs').create(recursive: true);
  }

  final phonePacks = PhonePacks(root: packsRoot, voice: launcher.clipVoice);
  void Function(List<String>)? onSharedSentences;

  // A controller for the settings as saved now. Not closed: an earlier action
  // may still be polling its own client.
  ServiceController controller() => ServiceController(
        client: ServiceClient(settings.url, settings.token),
        speaker: speaker,
        packsRoot: packsRoot,
        status: status,
        onPackInstalled: () => packsChanged.value++,
      );

  Future<void> open(WidgetBuilder builder) async {
    await navigator.currentState?.push(
      MaterialPageRoute<void>(builder: builder),
    );
  }

  Future<void> openServer() => open(
        (_) => ServerScreen(
          initialUrl: settings.url,
          initialToken: settings.token,
          save: settings.save,
        ),
      );

  void openLibrary() => open(
        (_) => LibraryScreen(
          controller: controller,
          status: status,
          onServer: openServer,
        ),
      );

  /// Whether a share can go to the server; says so when it cannot.
  bool canShare() {
    if (settings.isConfigured) return true;
    status.value = 'Set the server address and token first.';
    speaker.speak('Set the server address and token first, then share again.');
    openServer();
    return false;
  }

  // After the first frame: a share that started the app may need the
  // navigator, to ask for the server.
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => ShareReceiver().listen(
      (file) async {
        if (canShare()) await controller().processSharedFile(file);
      },
      onText: (text) async {
        final sentences = sharedSentences(text);
        if (sentences != null) {
          onSharedSentences?.call(sentences);
          return;
        }
        // Without a link there is nothing to send, so no server is needed to
        // say that the share holds nothing.
        if (ServiceController.youtubeLinkIn(text) == null || canShare()) {
          await controller().processSharedText(text);
        }
      },
      onFailed: () {
        status.value = 'Could not read the shared file.';
        speaker.speak('Could not read the shared file.');
      },
    ),
  );

  runApp(
    EarshadowApp(
      navigatorKey: navigator,
      services: AppServices(
        prefs: prefs,
        loadPacks: PackRepository().list,
        loadHistory: () async => (await FileHistory.open()).load(),
        forgetHistory: (id) async => (await FileHistory.open()).forget(id),
        session: launcher,
        speaker: speaker,
        meanings: launcher.meaningModels,
        loadScoring: () async => ScoringSettings.load(
          prefs,
          SecureKeyStore(),
          importFile: await ScoringSettings.debugKeyImportFile(),
        ),
        preview: launcher.preview,
        stopPreview: launcher.stopPreview,
        microphone: launcher.microphone,
        earbudsConnected: device.earbudsConnected,
        moveToBack: device.moveToBack,
        openLibrary: openLibrary,
        openServer: openServer,
        saveSentences: (name, sentences, {onClip}) async {
          await phonePacks.save(name, sentences, onClip: onClip);
          packsChanged.value++;
        },
        removePack: (Pack pack) => phonePacks.remove(pack),
        listenForSharedSentences: (onShared) => onSharedSentences = onShared,
        packsChanged: packsChanged,
        serviceStatus: status,
        listenForShortcut: (onStart) => const QuickActions().initialize((type) {
          if (type == 'start_session') onStart();
        }),
      ),
    ),
  );
}
