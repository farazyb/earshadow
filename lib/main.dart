import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:quick_actions/quick_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio/adapters.dart';
import 'audio/session_launcher.dart';
import 'pack/pack_repository.dart';
import 'scoring/scoring_settings.dart';
import 'service/service_client.dart';
import 'service/service_controller.dart';
import 'service/service_settings.dart';
import 'service/share_receiver.dart';
import 'ui/library_screen.dart';
import 'ui/scoring_screen.dart';
import 'ui/setup_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ShadowingApp());
}

class ShadowingApp extends StatefulWidget {
  const ShadowingApp({super.key});

  @override
  State<ShadowingApp> createState() => _ShadowingAppState();
}

class _ShadowingAppState extends State<ShadowingApp> {
  final _navigator = GlobalKey<NavigatorState>();
  final _speaker = SessionLauncher.instance.speaker;
  final _status = ValueNotifier<String>('');
  final _packsChanged = ValueNotifier<int>(0);
  ServiceSettings? _settings;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      _settings = ServiceSettings(prefs);
      ShareReceiver().listen(_onShared, onText: _onSharedText, onFailed: () {
        _status.value = 'Could not read the shared file.';
        _speaker.speak('Could not read the shared file.');
      });
    });
  }

  Future<Directory> _packsRoot() async {
    final base = await getExternalStorageDirectory();
    return Directory('${base!.path}/packs').create(recursive: true);
  }

  /// A controller for the settings as saved now.
  ServiceController _controller() {
    final settings = _settings!;
    // Not closed: an earlier action may still be polling its own client.
    return ServiceController(
      client: ServiceClient(settings.url, settings.token),
      speaker: _speaker,
      packsRoot: _packsRoot,
      status: _status,
      onPackInstalled: () => _packsChanged.value++,
    );
  }

  Future<void> _onShared(File file) async {
    final settings = _settings!;
    if (!settings.isConfigured) {
      _status.value = 'Set the server address and token first.';
      _speaker.speak('Set the server address and token first, then share again.');
      _openLibrary();
      return;
    }
    await _controller().processSharedFile(file);
  }

  Future<void> _onSharedText(String text) async {
    if (!_settings!.isConfigured) {
      _status.value = 'Set the server address and token first.';
      _speaker.speak('Set the server address and token first, then share again.');
      _openLibrary();
      return;
    }
    await _controller().processSharedText(text);
  }

  void _openLibrary() {
    _navigator.currentState?.push(MaterialPageRoute<void>(
      builder: (_) => LibraryScreen(
        controller: _controller,
        status: _status,
        initialUrl: _settings!.url,
        initialToken: _settings!.token,
        saveSettings: _settings!.save,
      ),
    ));
  }

  Future<void> _openScoring() async {
    final settings = await ScoringSettings.load(
      await SharedPreferences.getInstance(),
      SecureKeyStore(),
      importFile: await ScoringSettings.debugKeyImportFile(),
    );
    _navigator.currentState?.push(MaterialPageRoute<void>(
      builder: (_) => ScoringScreen(
        initialKey: settings.key,
        initialEnabled: settings.enabled,
        initialPassScore: settings.passScore,
        initialPhoneMic: settings.phoneMic,
        save: (key, enabled, passScore, phoneMic) => settings.save(
          key: key,
          enabled: enabled,
          passScore: passScore,
          phoneMic: phoneMic,
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigator,
      title: 'Screenless shadowing',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      home: SetupScreen(
        loadPacks: PackRepository().list,
        start: SessionLauncher.instance.start,
        stop: SessionLauncher.instance.stop,
        resume: SessionLauncher.instance.resume,
        listenForShortcut: (onStart) => const QuickActions().initialize((type) {
          if (type == 'start_session') onStart();
        }),
        lastPackId: () async =>
            PrefsProgressStore(await SharedPreferences.getInstance())
                .loadLastPackId(),
        openLibrary: _openLibrary,
        openScoring: _openScoring,
        packsChanged: _packsChanged,
      ),
    );
  }
}
