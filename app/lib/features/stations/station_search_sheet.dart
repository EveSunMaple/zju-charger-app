import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../state/app_state.dart';

Future<void> showStationSearchSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x663B342A),
    builder: (_) => const _StationSearchSheet(),
  );
}

class _StationSearchSheet extends ConsumerStatefulWidget {
  const _StationSearchSheet();

  @override
  ConsumerState<_StationSearchSheet> createState() =>
      _StationSearchSheetState();
}

class _StationSearchSheetState extends ConsumerState<_StationSearchSheet> {
  final TextEditingController _controller = TextEditingController();
  String _query = '';
  bool _onlyFree = false;
  bool _sortByFree = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    final query = _query.trim().toLowerCase();
    final items = state.positions.where((item) {
      final station = item.station;
      if (_onlyFree && station.free <= 0) return false;
      if (query.isEmpty) return true;
      return station.name.toLowerCase().contains(query) ||
          station.campusName.toLowerCase().contains(query) ||
          station.provider.toLowerCase().contains(query);
    }).toList();
    items.sort((a, b) {
      if (_sortByFree) {
        final byFree = b.station.free.compareTo(a.station.free);
        if (byFree != 0) return byFree;
      }
      return a.distance.compareTo(b.distance);
    });

    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final availableHeight =
        MediaQuery.sizeOf(context).height * 0.88 - viewInsets;
    final maxHeight = availableHeight < 300 ? 300.0 : availableHeight;
    final bottom = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        decoration: const BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: AppColors.line)),
        ),
        padding: EdgeInsets.fromLTRB(16, 16, 16, 12 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '全部站点',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),
                ),
                Text(
                  '${items.length} / ${state.snapshot.stations.length} 站',
                  style: AppText.small,
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, size: 20),
                  color: AppColors.sub,
                ),
              ],
            ),
            TextField(
              controller: _controller,
              onChanged: (value) => setState(() => _query = value),
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 13.5, color: AppColors.text),
              decoration: InputDecoration(
                hintText: '搜索站点或校区',
                hintStyle: const TextStyle(fontSize: 13, color: AppColors.sub),
                prefixIcon: const Icon(Icons.search, size: 19),
                prefixIconColor: AppColors.sub,
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除搜索',
                        onPressed: () {
                          _controller.clear();
                          setState(() => _query = '');
                        },
                        icon: const Icon(Icons.cancel, size: 18),
                        color: AppColors.sub,
                      ),
                isDense: true,
                filled: true,
                fillColor: AppColors.dim,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppColors.line),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppColors.accent),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilterChip(
                  label: const Text('仅看有空位'),
                  selected: _onlyFree,
                  onSelected: (value) => setState(() => _onlyFree = value),
                  selectedColor: const Color(0x1AA26B4A),
                  checkmarkColor: AppColors.accent,
                  backgroundColor: AppColors.dim,
                  side: const BorderSide(color: AppColors.line),
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    color: _onlyFree ? AppColors.accent : AppColors.sub,
                    fontWeight: FontWeight.w600,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                FilterChip(
                  label: Text(_sortByFree ? '按空闲数排序' : '按距离排序'),
                  selected: _sortByFree,
                  onSelected: (value) => setState(() => _sortByFree = value),
                  selectedColor: const Color(0x1AA26B4A),
                  checkmarkColor: AppColors.accent,
                  backgroundColor: AppColors.dim,
                  side: const BorderSide(color: AppColors.line),
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    color: _sortByFree ? AppColors.accent : AppColors.sub,
                    fontWeight: FontWeight.w600,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: items.isEmpty
                  ? _EmptyResult(
                      onReset: () {
                        _controller.clear();
                        setState(() {
                          _query = '';
                          _onlyFree = false;
                          _sortByFree = false;
                        });
                      },
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 8),
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 7),
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return _StationRow(
                          item: item,
                          selected: item.station.name == state.target.name,
                          onTap: () {
                            ref
                                .read(appStateProvider.notifier)
                                .selectStation(item.station.name);
                            Navigator.of(context).pop();
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StationRow extends StatelessWidget {
  const _StationRow({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final StationDistance item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final station = item.station;
    final hasFree = station.free > 0;
    final notes = <String>[
      if (station.campusName.isNotEmpty) station.campusName,
      if (station.fault > 0) '故障 ${station.fault}',
      if (station.offline > 0) '离线设备 ${station.offline}',
    ];
    return Material(
      color: selected ? const Color(0x0FA26B4A) : AppColors.dim,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(11, 9, 10, 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? const Color(0x44A26B4A) : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      station.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${formatDistance(item.distance)}'
                      '${notes.isEmpty ? '' : ' · ${notes.join(' · ')}'}',
                      style: AppText.tiny,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${station.free}',
                    style: AppText.number.copyWith(
                      fontSize: 19,
                      height: 1,
                      fontWeight: FontWeight.w800,
                      color: hasFree ? AppColors.free : AppColors.busy,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text('空闲 / ${station.total}', style: AppText.tiny),
                ],
              ),
              const SizedBox(width: 5),
              Icon(
                selected ? Icons.check_circle : Icons.chevron_right,
                size: 18,
                color: selected ? AppColors.accent : AppColors.sub,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyResult extends StatelessWidget {
  const _EmptyResult({required this.onReset});

  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '没有匹配的站点',
              style: TextStyle(fontSize: 13, color: AppColors.sub),
            ),
            const SizedBox(height: 8),
            TextButton(onPressed: onReset, child: const Text('清除筛选')),
          ],
        ),
      ),
    );
  }
}
