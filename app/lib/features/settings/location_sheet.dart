import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/station_metrics.dart';
import '../../core/theme.dart';
import '../../state/app_state.dart';

Future<void> showLocationSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x663B342A),
    builder: (_) => const _LocationSheet(),
  );
}

class _LocationSheet extends ConsumerWidget {
  const _LocationSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final service = ref.watch(locationServiceProvider);
    final repository = ref.watch(snapshotRepositoryProvider);
    final snapshot = state.snapshot;
    final centers = campusCenters(snapshot);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final live = state.hasLivePosition;
    final source = snapshot.source == 'api' || snapshot.source == 'cache'
        ? '在线数据服务'
        : '内置离线快照';

    Future<void> showMessage(String message) async {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }

    Future<void> locate() async {
      await notifier.locate();
    }

    Future<void> openAppSettings() async {
      await service.openAppSettings();
    }

    Future<void> openLocationSettings() async {
      await service.openLocationSettings();
    }

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      padding: EdgeInsets.fromLTRB(18, 18, 18, 20 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '定位与数据',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, size: 20),
                  color: AppColors.sub,
                ),
              ],
            ),
            _Section(
              title: '当前位置',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        live
                            ? Icons.my_location
                            : Icons.location_searching_outlined,
                        size: 18,
                        color: live ? AppColors.free : AppColors.warn,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _statusDetail(state),
                          style: const TextStyle(
                            fontSize: 12,
                            height: 1.55,
                            color: AppColors.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _locationActions(
                      state: state,
                      onLocate: locate,
                      onOpenAppSettings: openAppSettings,
                      onOpenLocationSettings: openLocationSettings,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _Section(
              title: '未定位时的距离基准',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    live
                        ? '当前使用实时定位；以下校区中心不会影响实时距离。'
                        : '当前按「${state.fallbackCampusName}」中心估算，选择一个校区作为距离基准：',
                    style: const TextStyle(
                      fontSize: 11.5,
                      height: 1.5,
                      color: AppColors.sub,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 7,
                    runSpacing: 6,
                    children: [
                      for (final center in centers)
                        ChoiceChip(
                          label: Text(center.name),
                          selected: center.id == state.fallbackCampusId,
                          onSelected: live
                              ? null
                              : (_) => notifier.selectFallbackCampus(center.id),
                          selectedColor: const Color(0x1AA26B4A),
                          backgroundColor: AppColors.dim,
                          side: const BorderSide(color: AppColors.line),
                          labelStyle: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: center.id == state.fallbackCampusId
                                ? AppColors.accent
                                : AppColors.sub,
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _Section(
              title: '数据服务',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _InfoRow(label: '当前来源', value: source),
                  _InfoRow(
                    label: '服务地址',
                    value: repository.apiBaseUrl.trim().isEmpty
                        ? '未配置 API_BASE_URL'
                        : repository.apiBaseUrl,
                  ),
                  _InfoRow(
                    label: '快照时间',
                    value:
                        '${formatTimestamp(snapshot.fetchedAt)} '
                        '（${formatAge(snapshot.fetchedAt)}）',
                  ),
                  _InfoRow(
                    label: '数据规模',
                    value:
                        '${snapshot.stationCount} 站 · '
                        '${snapshot.deviceCount} 设备 · '
                        '${snapshot.portTotal} 插口',
                  ),
                  if (isSnapshotStale(snapshot.fetchedAt)) ...[
                    const SizedBox(height: 6),
                    const Text(
                      '当前快照已超过 5 分钟没有更新，请检查数据服务后重试。',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.5,
                        color: AppColors.warn,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (repository.apiBaseUrl.trim().isEmpty) ...[
                    const SizedBox(height: 6),
                    const Text(
                      '这个构建未设置数据服务地址。部署后端后，用 '
                      '--dart-define=API_BASE_URL=https://你的域名 重新构建即可接入实时数据。',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.5,
                        color: AppColors.sub,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: state.refreshing
                        ? null
                        : () async {
                            final result = await notifier.refresh();
                            await showMessage(result.message);
                          },
                    icon: state.refreshing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh, size: 17),
                    label: Text(state.refreshing ? '正在刷新…' : '重新获取完整快照'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              '定位只在本机用于计算距离与方向，不会上传。收藏和匿名设备 ID '
              '也只保存在本机。桩体排布为示意，不代表现场实际几何位置。',
              style: TextStyle(
                fontSize: 10.5,
                height: 1.55,
                color: AppColors.sub,
              ),
            ),
            const SizedBox(height: 14),
            Material(
              color: AppColors.accent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => Navigator.of(context).pop(),
                child: const SizedBox(
                  height: 44,
                  child: Center(
                    child: Text(
                      '完成',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.card,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _locationActions({
    required AppState state,
    required Future<void> Function() onLocate,
    required Future<void> Function() onOpenAppSettings,
    required Future<void> Function() onOpenLocationSettings,
  }) {
    switch (state.locationStatus) {
      case LocationStatus.live:
        return [
          OutlinedButton.icon(
            onPressed: onLocate,
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('重新定位'),
          ),
        ];
      case LocationStatus.locating:
        return const [
          OutlinedButton(
            onPressed: null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 8),
                Text('定位中…'),
              ],
            ),
          ),
        ];
      case LocationStatus.denied:
        return [
          FilledButton(onPressed: onLocate, child: const Text('开启定位')),
          TextButton(onPressed: onOpenAppSettings, child: const Text('系统设置')),
        ];
      case LocationStatus.deniedForever:
        return [
          FilledButton(
            onPressed: onOpenAppSettings,
            child: const Text('去系统设置开启'),
          ),
        ];
      case LocationStatus.serviceDisabled:
        return [
          FilledButton(
            onPressed: onOpenLocationSettings,
            child: const Text('打开系统定位'),
          ),
        ];
      case LocationStatus.unavailable:
      case LocationStatus.idle:
        return [FilledButton(onPressed: onLocate, child: const Text('重试定位'))];
    }
  }

  String _statusDetail(AppState state) {
    switch (state.locationStatus) {
      case LocationStatus.live:
        final accuracy = state.accuracy;
        final accuracyText = accuracy == null
            ? ''
            : '，精度约 ±${accuracy.round()} 米';
        return '已获得真实位置$accuracyText。距离与方向已从 GPS WGS-84 '
            '纠偏到高德 GCJ-02 坐标系。';
      case LocationStatus.locating:
        return '正在获取当前位置，首次定位可能需要几秒。';
      case LocationStatus.denied:
        return '未获得定位权限，当前按「${state.fallbackCampusName}」中心估算距离。'
            '开启后会自动锁定最近有空位的站点。';
      case LocationStatus.deniedForever:
        return '定位权限已被系统关闭。请到系统设置里允许「浙大充电桩」使用位置信息。';
      case LocationStatus.serviceDisabled:
        return '手机的系统定位开关没有打开，请先打开定位服务。';
      case LocationStatus.unavailable:
        return '暂时无法取得当前位置，当前按「${state.fallbackCampusName}」中心估算。';
      case LocationStatus.idle:
        return '尚未开始定位。点击「重试定位」获取当前位置。';
    }
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 12),
      decoration: BoxDecoration(
        color: AppColors.dim,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.sub,
            ),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11.5, color: AppColors.sub),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 11.5,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: AppColors.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
