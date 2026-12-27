import 'dart:async';

import 'package:screenless_shadowing/meaning/translator.dart';

/// Stands in for the phone's translator, which runs only on a device. Its
/// translations name the language, so a test can tell them from the English.
class FakeTranslator implements Translator {
  /// Languages whose model is on the phone.
  final models = <String>{};
  final downloads = <String>[];
  final translated = <String>[];

  /// Holds a download back, as waiting for Wi-Fi does.
  Completer<void>? downloadGate;
  Object? downloadFails;

  /// Holds a translation back, as a stuck plugin would.
  Completer<void>? translateGate;

  @override
  Future<bool> hasModel(String language) async => models.contains(language);

  @override
  Future<void> download(String language) async {
    downloads.add(language);
    await downloadGate?.future;
    if (downloadFails != null) throw downloadFails!;
    models.add(language);
  }

  @override
  Future<String> translate(String text, String language) async {
    translated.add(text);
    await translateGate?.future;
    return '$language: $text';
  }
}
