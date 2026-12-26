import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio/adapters.dart';
import '../audio/session_control.dart';
import '../engine/ports.dart';
import '../pack/pack.dart';
import '../scoring/scoring_settings.dart';
import '../service/service_settings.dart';
import 'add_sentences_screen.dart';
import 'app_services.dart';
import 'pack_screen.dart';
import 'packs_screen.dart';
import 'progress_screen.dart';
import 'ready_screen.dart';
import 'result_screen.dart';
import 'session_screen.dart';
import 'settings_screen.dart';
import 'today_screen.dart';
import 'welcome_screen.dart';

/// Picks the screen: a running session, the count before one, its result,
/// the first launch, or the four destinations of the bottom bar.
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.services});

  final AppServices services;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _welcomeDone = 'welcome.done';

  late final _progress = PrefsProgressStore(widget.services.prefs);
  late final _masteryStore = PrefsMasteryStore(widget.services.prefs);
  late final _server = ServiceSettings(widget.services.prefs);

  int _tab = 0;
  List<Pack>? _packs;
  String? _lastPackId;
  Map<String, Map<String, Mastery>> _mastery = const {};
  ScoringSettings? _scoring;
  String? _error;

  /// The pack being counted down to.
  Pack? _ready;
  bool _welcome = false;
  bool _shortcutWaiting = false;
  late SessionStatus _status = widget.services.session.status.value;

  @override
  void initState() {
    super.initState();
    final services = widget.services;
    // Someone who has already practised is not on a first launch.
    _welcome = !(services.prefs.getBool(_welcomeDone) ?? false) &&
        services.prefs.getString('lastPackId') == null;
    services.session.status.addListener(_onStatus);
    services.packsChanged.addListener(_load);
    services.listenForShortcut?.call(_onShortcut);
    services.listenForSharedSentences?.call(_addSentences);
    _load();
    _loadScoring();
  }

  @override
  void dispose() {
    widget.services.session.status.removeListener(_onStatus);
    widget.services.packsChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final packs = await widget.services.loadPacks();
      final last = await _progress.loadLastPackId();
      final mastery = <String, Map<String, Mastery>>{
        for (final pack in packs) pack.id: await _masteryStore.load(pack.id),
      };
      if (!mounted) return;
      setState(() {
        _packs = packs;
        _lastPackId = last;
        _mastery = mastery;
      });
      if (_shortcutWaiting) {
        _shortcutWaiting = false;
        _onShortcut();
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not load practice material: $e');
      }
    }
  }

  Future<void> _loadScoring() async {
    final scoring = await widget.services.loadScoring();
    if (mounted) setState(() => _scoring = scoring);
  }

  void _onStatus() {
    if (!mounted) return;
    final before = _status;
    final now = widget.services.session.status.value;
    setState(() => _status = now);
    // Passes, the last pack and an imported key all change during a session.
    if (before is SessionRunning && now is! SessionRunning) {
      _load();
      _loadScoring();
    }
  }

  Pack? get _lastPack {
    final packs = _packs;
    if (packs == null || packs.isEmpty) return null;
    return packs.firstWhere(
      (p) => p.id == _lastPackId,
      orElse: () => packs.first,
    );
  }

  int _passed(Pack pack) {
    final marks = _mastery[pack.id] ?? const {};
    return pack.sentences
        .where((s) => marks[s.id] == Mastery.mastered)
        .length;
  }

  void _popToRoot() =>
      Navigator.of(context).popUntil((route) => route.isFirst);

  /// Every start, the shortcut's included, goes through Get ready.
  void _getReady(Pack pack) {
    _popToRoot();
    unawaited(widget.services.stopPreview());
    widget.services.session.dismiss();
    setState(() {
      _ready = pack;
      _error = null;
    });
  }

  Future<void> _begin(Pack pack) async {
    setState(() => _ready = null);
    try {
      await widget.services.session.start(pack);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _tab = 0;
          _error = 'Could not start the session: $e';
        });
      }
    }
  }

  void _onShortcut() {
    // A cold start delivers the shortcut before the packs have loaded, and
    // may deliver it more than once.
    if (_packs == null) {
      _shortcutWaiting = true;
      return;
    }
    if (widget.services.session.status.value is SessionRunning) {
      _popToRoot();
      unawaited(widget.services.session.resume());
      return;
    }
    final pack = _lastPack;
    if (_ready == null && pack != null) _getReady(pack);
  }

  void _addSentences([List<String> sentences = const []]) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AddSentencesScreen(
          services: widget.services,
          sentences: sentences,
        ),
      ),
    );
  }

  Future<void> _remove(Pack pack) async {
    await widget.services.removePack(pack);
    await _progress.forget(pack.id);
    await _masteryStore.forget(pack.id);
    await _load();
  }

  Future<void> _finishWelcome() async {
    await widget.services.prefs.setBool(_welcomeDone, true);
    if (mounted) setState(() => _welcome = false);
  }

  void _openPack(Pack pack) {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => PackScreen(
              pack: pack,
              loadMastery: () => _masteryStore.load(pack.id),
              preview: widget.services.preview,
              stopPreview: widget.services.stopPreview,
              onPractise: () => _getReady(pack),
              onRemove: pack.location.isAsset ? null : () => _remove(pack),
            ),
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    final services = widget.services;
    final status = _status;
    if (status is SessionRunning) {
      return SessionScreen(
        running: status,
        control: services.session,
        onLeave: services.moveToBack,
      );
    }
    final ready = _ready;
    if (ready != null) {
      return ReadyScreen(
        speaker: services.speaker,
        earbudsConnected: services.earbudsConnected,
        onBegin: () => _begin(ready),
        onCancel: () => setState(() => _ready = null),
      );
    }
    if (status is SessionEnded) {
      return ResultScreen(
        ended: status,
        onDone: () {
          setState(() => _tab = 0);
          services.session.dismiss();
        },
        onCarryOn: () => _getReady(status.pack),
      );
    }
    if (_welcome) {
      return WelcomeScreen(
        microphone: services.microphone,
        scoring: _scoring,
        onFinish: _finishWelcome,
      );
    }
    return Scaffold(
      body: _destination(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.play_circle_outline),
            selectedIcon: Icon(Icons.play_circle),
            label: 'Today',
          ),
          NavigationDestination(
            icon: Icon(Icons.library_music_outlined),
            selectedIcon: Icon(Icons.library_music),
            label: 'Packs',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: 'Progress',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }

  Widget _destination() {
    final scored = _scoring?.enabled ?? true;
    final last = _lastPack;
    switch (_tab) {
      case 1:
        return PacksScreen(
          packs: _packs ?? const [],
          passed: _passed,
          status: widget.services.serviceStatus,
          onOpen: _openPack,
          onAdd: _addSentences,
          onGetMore: widget.services.openLibrary,
        );
      case 2:
        return ProgressScreen(
          packs: _packs ?? const [],
          passed: _passed,
          scored: scored,
          onStart: last == null ? null : () => _getReady(last),
        );
      case 3:
        return SettingsScreen(
          scoring: _scoring,
          serverAddress: _server.url,
          onChanged: () => setState(() {}),
          onServer: () async {
            await widget.services.openServer();
            if (mounted) setState(() {});
          },
        );
      default:
        return TodayScreen(
          pack: last,
          passed: last == null ? 0 : _passed(last),
          loading: _packs == null && _error == null,
          scored: scored,
          hasKey: _scoring?.hasKey ?? true,
          error: _error,
          onStart: () => _getReady(last!),
          onChangePack: () => setState(() => _tab = 1),
          onChangeMode: () => setState(() => _tab = 3),
        );
    }
  }
}
