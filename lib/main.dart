import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio/adapters.dart';
import 'audio/session_launcher.dart';
import 'pack/pack_repository.dart';
import 'ui/setup_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ShadowingApp());
}

class ShadowingApp extends StatelessWidget {
  const ShadowingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Screenless shadowing',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      home: SetupScreen(
        loadPacks: PackRepository().list,
        start: SessionLauncher.instance.start,
        stop: SessionLauncher.instance.stop,
        lastPackId: () async =>
            PrefsProgressStore(await SharedPreferences.getInstance())
                .loadLastPackId(),
      ),
    );
  }
}
