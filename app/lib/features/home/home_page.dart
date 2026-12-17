import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/push_service.dart';
import '../../core/theme.dart';
import '../../models/snapshot.dart';
import '../../state/app_state.dart';
import '../../state/preferences_state.dart';
import '../../state/reminder_service.dart';
import '../settings/location_sheet.dart';
import 'hero_card.dart';
import 'location_notice.dart';
import 'radar_card.dart';
import 'scene_card.dart';
import 'top_bar.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage>
    with WidgetsBindingObserver {
  final GlobalKey _sceneKey = GlobalKey();
  late final ScrollController _scrollController = ScrollController(
    keepScrollOffset: false,
  );
  late final PushService _pushService;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pollTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(ref.read(appStateProvider.notifier).refresh(silent: true));
    });
    _pushService = ref.read(pushServiceProvider);
    _pushService.openedStation.addListener(_onOpenedStation);
    if (_pushService.openedStation.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onOpenedStation());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final notifier = ref.read(appStateProvider.notifier);
      unawaited(notifier.locate());
      unawaited(notifier.refresh(silent: true));
      unawaited(_initPushAndSync());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _pushService.openedStation.removeListener(_onOpenedStation);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    if (lifecycleState != AppLifecycleState.resumed || !mounted) return;
    final notifier = ref.read(appStateProvider.notifier);
    unawaited(notifier.refresh(silent: true));
    final state = ref.read(appStateProvider);
    if (state.hasLivePosition) return;
    switch (state.locationStatus) {
      case LocationStatus.denied:
      case LocationStatus.deniedForever:
      case LocationStatus.serviceDisabled:
        // Re-check permission/location-service state without prompting again.
        unawaited(notifier.locate(requestPermission: false));
      case LocationStatus.idle:
      case LocationStatus.locating:
      case LocationStatus.unavailable:
      case LocationStatus.live:
        break;
    }
  }

  Future<void> _initPushAndSync() async {
    await _pushService.init();
    if (!mounted) return;
    final reminderService = ref.read(reminderServiceProvider);
    final reminders = ref.read(stationPrefsProvider).reminders;
    if (reminderService.available && reminders.isNotEmpty) {
      await reminderService.sync(reminders);
    }
  }

  void _onOpenedStation() {
    final name = _pushService.openedStation.value;
    if (name == null || name.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(appStateProvider.notifier).selectStation(name);
      final context = _sceneKey.currentContext;
      if (context == null) return;
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        alignment: 0,
      );
    });
  }

  void _scrollToScene(Station _) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _sceneKey.currentContext;
      if (context == null) return;
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        alignment: 0,
      );
    });
  }

  Future<void> _onPullToRefresh() async {
    final result = await ref
        .read(appStateProvider.notifier)
        .refresh(silent: true);
    if (!mounted || result.ok) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(result.message)));
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      floatingActionButton: FloatingActionButton.small(
        heroTag: 'settings',
        tooltip: '定位与数据',
        backgroundColor: AppColors.card,
        foregroundColor: AppColors.accent,
        elevation: 4,
        onPressed: () => showLocationSheet(context),
        child: const Icon(Icons.tune, size: 19),
      ),
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: AppColors.accent,
          backgroundColor: AppColors.card,
          onRefresh: _onPullToRefresh,
          child: SingleChildScrollView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(14, 10, 14, 24 + bottom),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    const TopBar(),
                    const LocationNotice(),
                    const HeroCard(),
                    KeyedSubtree(key: _sceneKey, child: const SceneCard()),
                    RadarCard(onSelect: _scrollToScene),
                    const _Footer(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Footer extends ConsumerWidget {
  const _Footer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appStateProvider);
    final source = state.snapshot.source == 'api' ? '在线数据服务' : '内置离线快照';
    final stale = isSnapshotStale(state.snapshot.fetchedAt);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text(
        '数据来源：量子新能 · $source${stale ? '（完整快照已过期）' : ''}\n'
        '状态仅供参考，请以现场指示灯为准',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 10, height: 1.7, color: AppColors.sub),
      ),
    );
  }
}
