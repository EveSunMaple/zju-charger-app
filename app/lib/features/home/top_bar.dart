import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../stations/station_search_sheet.dart';

class TopBar extends ConsumerWidget {
  const TopBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appStateProvider);
    final snapshot = state.snapshot;
    final stale = isSnapshotStale(snapshot.fetchedAt);
    final statusColor = switch (state.locationStatus) {
      LocationStatus.live => AppColors.free,
      LocationStatus.locating => AppColors.accent,
      LocationStatus.unavailable => AppColors.warn,
      LocationStatus.idle => AppColors.sub,
      LocationStatus.denied ||
      LocationStatus.deniedForever ||
      LocationStatus.serviceDisabled => AppColors.fault,
    };
    final sourceLabel = snapshot.source == 'api' ? '数据' : '快照';

    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 4, 2, 2),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: AppColors.accent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: const Icon(Icons.bolt, size: 15, color: AppColors.card),
          ),
          const SizedBox(width: 8),
          const Text(
            '浙大充电桩',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              color: AppColors.text,
            ),
          ),
          IconButton(
            tooltip: '搜索全部站点',
            onPressed: () => showStationSearchSheet(context),
            icon: const Icon(Icons.search_rounded, size: 20),
            color: AppColors.sub,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(state.locationLabel, style: AppText.small),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Text('·', style: AppText.small),
                    ),
                    Text(
                      '$sourceLabel ${formatSnapshotTime(snapshot.fetchedAt)} · '
                      '${formatAge(snapshot.fetchedAt)}',
                      style: AppText.small.copyWith(
                        color: stale ? AppColors.warn : AppColors.sub,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
