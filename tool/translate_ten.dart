// Prints how ten sentences of the everyday pack translate, to judge the
// quality of the phone's translator, which runs only on a device:
//
//   flutter run -t tool/translate_ten.dart -d <emulator> --dart-define=LANGUAGE=es
//
// It installs over the app and keeps its data; build and install the app again
// afterwards. The model downloads on Wi-Fi the first time.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/meaning/mlkit_translator.dart';

const _language = String.fromEnvironment('LANGUAGE', defaultValue: 'es');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final manifest = jsonDecode(
    await rootBundle.loadString('assets/packs/everyday/manifest.json'),
  ) as Map<String, dynamic>;
  // Every fourth of the forty: short, middle and long ones.
  final sentences = [
    for (var i = 0; i < 40; i += 4)
      (manifest['sentences'] as List)[i]['text'] as String,
  ];
  final translator = MlKitTranslator();
  debugPrint('[ten] $_language: waiting for the model');
  await translator.download(_language);
  final lines = <String>[
    for (final text in sentences)
      '$text -> ${await translator.translate(text, _language)}',
  ];
  for (final line in lines) {
    debugPrint('[ten] $line');
  }
  runApp(
    MaterialApp(
      home: Scaffold(
        body: SafeArea(child: ListView(children: [...lines.map(Text.new)])),
      ),
    ),
  );
}
