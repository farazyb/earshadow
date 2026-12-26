import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio/session_control.dart';
import '../engine/ports.dart';
import '../meaning/meaning_models.dart';
import '../pack/pack.dart';
import '../review/history.dart';
import '../scoring/scoring_settings.dart';

/// Everything the screens reach outside themselves.
class AppServices {
  const AppServices({
    required this.prefs,
    required this.loadPacks,
    required this.loadHistory,
    required this.session,
    required this.speaker,
    required this.meanings,
    required this.loadScoring,
    required this.preview,
    required this.stopPreview,
    required this.microphone,
    required this.earbudsConnected,
    required this.moveToBack,
    required this.openLibrary,
    required this.openServer,
    required this.packsChanged,
    required this.serviceStatus,
    this.listenForShortcut,
  });

  final SharedPreferences prefs;
  final Future<List<Pack>> Function() loadPacks;

  /// Every try so far, oldest first.
  final Future<List<TryRecord>> Function() loadHistory;
  final SessionControl session;
  final CueSpeaker speaker;

  /// The translation models and voices meanings need.
  final MeaningModels meanings;
  final Future<ScoringSettings> Function() loadScoring;

  /// Plays one sentence outside a session.
  final Future<void> Function(Pack, Sentence) preview;
  final Future<void> Function() stopPreview;

  /// Whether the microphone may be used, asking for it when `request` is set.
  final Future<bool> Function({required bool request}) microphone;

  /// Null when the phone cannot be asked.
  final Future<bool?> Function() earbudsConnected;
  final Future<void> Function() moveToBack;

  /// Recordings on the computer that makes packs.
  final void Function() openLibrary;

  /// Where that computer is; completes when the screen is closed.
  final Future<void> Function() openServer;

  /// Fires when a pack was downloaded.
  final Listenable packsChanged;

  /// The last thing said about a download or upload.
  final ValueListenable<String> serviceStatus;

  /// Calls `onStartRequested` each time the home-screen shortcut is used,
  /// including the launch it caused.
  final void Function(void Function() onStartRequested)? listenForShortcut;
}
