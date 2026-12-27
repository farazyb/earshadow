import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../audio/adapters.dart';
import '../audio/session_control.dart';
import '../engine/ports.dart';
import '../meaning/meaning_settings.dart';
import '../pack/pack.dart';
import '../review/history.dart';
import '../review/review_book.dart';
import '../review/schedule.dart';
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

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  static const _welcomeDone = 'welcome.done';
  static const _minutesKey = 'today.minutes';

  late final _masteryStore = PrefsMasteryStore(widget.services.prefs);
  late final _progress = PrefsProgressStore(widget.services.prefs);
  late final _server = ServiceSettings(widget.services.prefs);
  late final _meaning = MeaningSettings(widget.services.prefs);
  late final _book = ReviewBook(widget.services.prefs, mastery: _masteryStore);

  int _tab = 0;
  List<Pack>? _packs;
  Map<String, Map<String, Mastery>> _mastery = const {};
  ScoringSettings? _scoring;
  String? _error;

  List<TryRecord>? _history;
  bool _historyUnreadable = false;

  /// What is being counted down to: a pack, chosen sentences, or with neither
  /// today's session.
  ({Pack? pack, List<PracticeItem>? items})? _ready;

  /// The chosen sentences of the session last begun, for Carry on.
  List<PracticeItem>? _items;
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
    WidgetsBinding.instance.addObserver(this);
    services.listenForShortcut?.call(_onShortcut);
    services.listenForSharedSentences?.call(_addSentences);
    _load();
    _loadScoring();
    _loadHistory();
  }

  @override
  void dispose() {
    widget.services.session.status.removeListener(_onStatus);
    widget.services.packsChanged.removeListener(_load);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The day may have changed while the app was away.
    if (state == AppLifecycleState.resumed && mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      final packs = await widget.services.loadPacks();
      await _book.load(packs);
      final mastery = <String, Map<String, Mastery>>{
        for (final pack in packs) pack.id: await _masteryStore.load(pack.id),
      };
      if (!mounted) return;
      setState(() {
        _packs = packs;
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

  Future<void> _loadHistory() async {
    try {
      final history = await widget.services.loadHistory();
      if (mounted) {
        setState(() {
          _history = history;
          _historyUnreadable = false;
        });
      }
    } on Object catch (e) {
      debugPrint('[progress] history unreadable: ${e.runtimeType}');
      if (mounted) setState(() => _historyUnreadable = true);
    }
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
      _loadHistory();
    }
  }

  /// Worked out on each read, since it changes with the day.
  ReadySentences? get _readyToday {
    final packs = _packs;
    return packs == null ? null : _book.ready(packs);
  }

  int get _minutes {
    final saved = widget.services.prefs.getInt(_minutesKey);
    return sessionMinutes.contains(saved) ? saved! : defaultSessionMinutes;
  }

  Future<void> _setMinutes(int minutes) async {
    await widget.services.prefs.setInt(_minutesKey, minutes);
    if (mounted) setState(() {});
  }

  int _passed(Pack pack) {
    final marks = _mastery[pack.id] ?? const {};
    return pack.sentences
        .where((s) => marks[s.id] == Mastery.mastered)
        .length;
  }

  /// A sentence a copied pack repeats counts once.
  int get _passedTotal => {
    for (final pack in _packs ?? const <Pack>[])
      for (final s in pack.sentences)
        if (_mastery[pack.id]?[s.id] == Mastery.mastered)
          PracticeItem(pack, s).key,
  }.length;

  void _selectTab(int tab) {
    setState(() => _tab = tab);
    // A session's last try may be written after its result shows, so Progress
    // reads again when opened.
    if (tab == 2) unawaited(_loadHistory());
  }

  void _popToRoot() =>
      Navigator.of(context).popUntil((route) => route.isFirst);

  /// Every start, the shortcut's included, goes through Get ready. Without a
  /// [pack] or [items] it is today's session.
  void _getReady({Pack? pack, List<PracticeItem>? items}) {
    _popToRoot();
    unawaited(widget.services.stopPreview());
    widget.services.session.dismiss();
    unawaited(widget.services.session.holdService());
    setState(() {
      _ready = (pack: pack, items: items);
      _error = null;
    });
  }

  Future<void> _begin(Pack? pack, List<PracticeItem>? items) async {
    setState(() {
      _ready = null;
      _items = items;
    });
    final session = widget.services.session;
    final length = Duration(minutes: _minutes);
    try {
      if (pack != null) {
        await session.start(pack);
      } else if (items != null) {
        await session.startSentences(items, length);
      } else {
        await session.startToday(_packs ?? const [], length);
      }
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
    if (_ready != null) return;
    if (_readyToday!.count > 0) {
      _getReady();
      return;
    }
    // The shortcut is used without looking, so say why nothing starts.
    _popToRoot();
    widget.services.session.dismiss();
    setState(() => _tab = 0);
    unawaited(widget.services.speaker.speak(nothingDue));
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
    await _book.forget(pack.id);
    await widget.services.forgetHistory(pack.id);
    await Future.wait([_load(), _loadHistory()]);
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
              review: (s) => _book.entry(PracticeItem(pack, s)),
              today: dayOf(clock.now()),
              preview: widget.services.preview,
              stopPreview: widget.services.stopPreview,
              onPractise: () => _getReady(pack: pack),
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
        meaningLanguage: _meaning.language,
        control: services.session,
        onLeave: services.moveToBack,
      );
    }
    final ready = _ready;
    if (ready != null) {
      return ReadyScreen(
        speaker: services.speaker,
        earbudsConnected: services.earbudsConnected,
        onBegin: () => _begin(ready.pack, ready.items),
        onCancel: () {
          unawaited(services.session.releaseService());
          setState(() => _ready = null);
        },
      );
    }
    if (status is SessionEnded) {
      return ResultScreen(
        ended: status,
        onDone: () {
          setState(() => _tab = 0);
          services.session.dismiss();
        },
        onCarryOn:
            status.pack == null &&
                    _items == null &&
                    (_readyToday?.count ?? 0) == 0
                ? null
                : () => _getReady(pack: status.pack, items: _items),
      );
    }
    if (_welcome) {
      return WelcomeScreen(
        microphone: services.microphone,
        scoring: _scoring,
        meaning: _meaning,
        models: services.meanings,
        onFinish: _finishWelcome,
      );
    }
    return Scaffold(
      body: _destination(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: _selectTab,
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
    final mode = _scoring?.mode ?? PracticeMode.scored;
    final ready = _readyToday;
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
          history: _packs == null ? null : _history,
          unreadable: _historyUnreadable,
          packs: _packs ?? const [],
          passed: _passedTotal,
          scored: _scoring?.active ?? true,
          now: clock.now(),
          onStart: (ready?.count ?? 0) == 0 ? null : _getReady,
          onPractise: (items) => _getReady(items: items),
        );
      case 3:
        return SettingsScreen(
          scoring: _scoring,
          meaning: _meaning,
          models: widget.services.meanings,
          serverAddress: _server.url,
          onChanged: () => setState(() {}),
          onServer: () async {
            await widget.services.openServer();
            if (mounted) setState(() {});
          },
        );
      default:
        return TodayScreen(
          ready: ready,
          minutes: _minutes,
          onMinutes: _setMinutes,
          mode: mode,
          hasKey: _scoring?.hasKey ?? true,
          error: _error,
          onStart: _getReady,
          onChangeMode: () => _selectTab(3),
        );
    }
  }
}
