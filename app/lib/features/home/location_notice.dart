import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../settings/location_sheet.dart';

/// Explains when distances are based on a campus centre instead of real GPS.
class LocationNotice extends ConsumerWidget {
  const LocationNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appStateProvider);
    if (state.hasLivePosition || state.locationStatus == LocationStatus.idle) {
      return const SizedBox.shrink();
    }
    final notifier = ref.read(appStateProvider.notifier);
    final service = ref.watch(locationServiceProvider);
    final locating = state.locationStatus == LocationStatus.locating;

    final (title, detail, actionLabel) = switch (state.locationStatus) {
      LocationStatus.locating => ('正在获取当前位置…', '首次定位可能需要几秒。', null),
      LocationStatus.denied => (
        '未获得定位权限',
        '当前按「${state.fallbackCampusName}」中心估算距离；开启定位后自动锁定最近有空位的站点。',
        '开启定位',
      ),
      LocationStatus.deniedForever => (
        '定位权限已关闭',
        '请在系统设置中允许「浙大充电桩」使用位置信息。',
        '去设置',
      ),
      LocationStatus.serviceDisabled => (
        '系统定位已关闭',
        '请打开手机定位开关；当前按「${state.fallbackCampusName}」中心估算距离。',
        '去开启',
      ),
      LocationStatus.unavailable => (
        '暂时无法获取当前位置',
        '当前按「${state.fallbackCampusName}」中心估算距离，可在「校区」中切换基准。',
        '重试定位',
      ),
      _ => ('', '', null),
    };

    Future<void> runAction() async {
      switch (state.locationStatus) {
        case LocationStatus.deniedForever:
          await service.openAppSettings();
        case LocationStatus.serviceDisabled:
          await service.openLocationSettings();
        default:
          await notifier.locate();
      }
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
      decoration: BoxDecoration(
        color: const Color(0x14B98A3F),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x40B98A3F)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: locating
                ? const Padding(
                    padding: EdgeInsets.all(3),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.accent,
                    ),
                  )
                : const Icon(
                    Icons.location_searching_outlined,
                    size: 19,
                    color: AppColors.warn,
                  ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: const TextStyle(
                    fontSize: 10.5,
                    height: 1.45,
                    color: AppColors.sub,
                  ),
                ),
              ],
            ),
          ),
          if (!locating) ...[
            const SizedBox(width: 4),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (actionLabel != null)
                  TextButton(
                    onPressed: runAction,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.accent,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      actionLabel,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                TextButton(
                  onPressed: () => showLocationSheet(context),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.sub,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 26),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('校区', style: TextStyle(fontSize: 10.5)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
