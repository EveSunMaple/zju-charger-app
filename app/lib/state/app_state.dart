import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/geo.dart';
import '../core/location_service.dart';
import '../core/station_metrics.dart';
import '../data/snapshot_repository.dart';
import '../models/snapshot.dart';
import 'preferences_state.dart';

enum SceneMode { threeD, topDown }

enum LocationStatus {
  idle,
  locating,
  live,
  denied,
  deniedForever,
  serviceDisabled,
  unavailable,
}

final snapshotProvider = Provider<ChargerSnapshot>((ref) {
  throw UnimplementedError('snapshotProvider must be overridden');
});

final snapshotRepositoryProvider = Provider<SnapshotRepository>(
  (ref) => SnapshotRepository(),
);

final locationServiceProvider = Provider<LocationService>(
  (ref) => const UnavailableLocationService(),
);

final appStateProvider = NotifierProvider<AppStateNotifier, AppState>(
  AppStateNotifier.new,
);

class StationDistance {
  const StationDistance({
    required this.station,
    required this.distance,
    required this.bearing,
  });

  final Station station;
  final double distance;
  final double bearing;
}

class AppState {
  const AppState({
    required this.snapshot,
    required this.target,
    required this.position,
    required this.locationStatus,
    required this.fallbackCampusId,
    required this.manualSelection,
    required this.mode,
    required this.refreshing,
    this.gpsPosition,
    this.accuracy,
    this.heading,
  });

  final ChargerSnapshot snapshot;
  final Station target;

  /// Effective origin in GCJ-02: the real fix when live, otherwise the
  /// selected campus centre. It is never derived backwards from the target.
  final GeoPoint position;

  final LocationStatus locationStatus;
  final int fallbackCampusId;
  final bool manualSelection;
  final SceneMode mode;
  final bool refreshing;
  final GeoPoint? gpsPosition;
  final double? accuracy;
  final double? heading;

  GeoPoint get myPosition => position;
  bool get hasLivePosition =>
      locationStatus == LocationStatus.live && gpsPosition != null;

  double get distanceToTarget =>
      haversine(position.lat, position.lon, target.lat, target.lon);

  double get bearingToTarget =>
      bearing(position.lat, position.lon, target.lat, target.lon);

  double get relativeBearing {
    final currentHeading = heading;
    if (currentHeading == null) return bearingToTarget;
    return (bearingToTarget - currentHeading + 360) % 360;
  }

  String get fallbackCampusName =>
      campusCenterFor(snapshot, fallbackCampusId)?.name ?? '默认校区';

  String get locationLabel {
    return switch (locationStatus) {
      LocationStatus.idle => '等待定位',
      LocationStatus.locating => '定位中…',
      LocationStatus.live =>
        accuracy == null ? '已定位' : '已定位 ±${accuracy!.round()}m',
      LocationStatus.denied => '未授权定位',
      LocationStatus.deniedForever => '定位权限已关闭',
      LocationStatus.serviceDisabled => '系统定位已关闭',
      LocationStatus.unavailable => '定位不可用',
    };
  }

  List<StationDistance> get positions {
    final items = snapshot.stations.map((station) {
      return StationDistance(
        station: station,
        distance: haversine(
          position.lat,
          position.lon,
          station.lat,
          station.lon,
        ),
        bearing: bearing(position.lat, position.lon, station.lat, station.lon),
      );
    }).toList();
    items.sort((a, b) => a.distance.compareTo(b.distance));
    return items;
  }

  AppState copyWith({
    ChargerSnapshot? snapshot,
    Station? target,
    GeoPoint? position,
    LocationStatus? locationStatus,
    int? fallbackCampusId,
    bool? manualSelection,
    SceneMode? mode,
    bool? refreshing,
    Object? gpsPosition = _unset,
    Object? accuracy = _unset,
    Object? heading = _unset,
  }) {
    return AppState(
      snapshot: snapshot ?? this.snapshot,
      target: target ?? this.target,
      position: position ?? this.position,
      locationStatus: locationStatus ?? this.locationStatus,
      fallbackCampusId: fallbackCampusId ?? this.fallbackCampusId,
      manualSelection: manualSelection ?? this.manualSelection,
      mode: mode ?? this.mode,
      refreshing: refreshing ?? this.refreshing,
      gpsPosition: identical(gpsPosition, _unset)
          ? this.gpsPosition
          : gpsPosition as GeoPoint?,
      accuracy: identical(accuracy, _unset)
          ? this.accuracy
          : accuracy as double?,
      heading: identical(heading, _unset) ? this.heading : heading as double?,
    );
  }
}

const Object _unset = Object();

class AppStateNotifier extends Notifier<AppState> {
  StreamSubscription<UserLocation>? _positionSub;
  StreamSubscription<double>? _headingSub;
  bool _locating = false;
  bool _fetching = false;

  @override
  AppState build() {
    final snapshot = ref.watch(snapshotProvider);
    final store = ref.watch(localStoreProvider);
    final center =
        campusCenterFor(snapshot, store.preferredCampusId) ??
        campusCenterFor(snapshot, null);
    if (center == null) {
      throw StateError('snapshot has no stations');
    }
    final target = _nearestAvailable(snapshot, center.center);
    final distance = haversine(
      center.center.lat,
      center.center.lon,
      target.lat,
      target.lon,
    );
    ref.onDispose(() {
      _positionSub?.cancel();
      _headingSub?.cancel();
    });
    return AppState(
      snapshot: snapshot,
      target: target,
      position: center.center,
      locationStatus: LocationStatus.idle,
      fallbackCampusId: center.id,
      manualSelection: false,
      mode: _modeForNewTarget(distance),
      refreshing: false,
    );
  }

  void selectStation(String name) {
    final next = _stationByName(state.snapshot, name);
    if (next == null) return;
    if (next.name == state.target.name && state.manualSelection) return;
    final distance = haversine(
      state.position.lat,
      state.position.lon,
      next.lat,
      next.lon,
    );
    state = state.copyWith(
      target: next,
      manualSelection: true,
      mode: _modeForNewTarget(distance),
    );
  }

  Future<void> selectFallbackCampus(int campusId) async {
    if (state.hasLivePosition) return;
    final center = campusCenterFor(state.snapshot, campusId);
    if (center == null) return;
    final target = _nearestAvailable(state.snapshot, center.center);
    final distance = haversine(
      center.center.lat,
      center.center.lon,
      target.lat,
      target.lon,
    );
    state = state.copyWith(
      position: center.center,
      fallbackCampusId: center.id,
      target: target,
      manualSelection: false,
      mode: _modeForNewTarget(distance),
      locationStatus: state.locationStatus == LocationStatus.idle
          ? LocationStatus.unavailable
          : state.locationStatus,
    );
    await ref.read(localStoreProvider).setPreferredCampus(center.id);
  }

  Future<bool> locate({bool requestPermission = true}) async {
    if (_locating) return state.hasLivePosition;
    _locating = true;
    final service = ref.read(locationServiceProvider);
    final hadLiveFix = state.hasLivePosition;
    if (!hadLiveFix) {
      state = state.copyWith(locationStatus: LocationStatus.locating);
    }
    try {
      final access = await service.ensureAccess(
        requestPermission: requestPermission,
      );
      if (access != LocationAccess.granted) {
        await _positionSub?.cancel();
        _positionSub = null;
        _dropLiveFix(_statusFor(access));
        return false;
      }
      _startHeadingWatch(service);
      _positionSub ??= service.watch().listen(
        _applyLocation,
        onError: (Object _) {
          _positionSub?.cancel();
          _positionSub = null;
          _dropLiveFix(LocationStatus.unavailable);
        },
      );
      final fix = await service.current();
      if (fix != null) _applyLocation(fix);
      if (!state.hasLivePosition) {
        state = state.copyWith(
          locationStatus: LocationStatus.unavailable,
          gpsPosition: null,
          accuracy: null,
        );
      }
      return state.hasLivePosition;
    } catch (_) {
      if (!state.hasLivePosition) {
        state = state.copyWith(
          locationStatus: LocationStatus.unavailable,
          gpsPosition: null,
          accuracy: null,
        );
      }
      return state.hasLivePosition;
    } finally {
      _locating = false;
    }
  }

  void _startHeadingWatch(LocationService service) {
    if (_headingSub != null) return;
    _headingSub = service.heading.listen((value) {
      if (!value.isFinite) return;
      state = state.copyWith(heading: (value % 360 + 360) % 360);
    }, onError: (Object _) {});
  }

  void _applyLocation(UserLocation fix) {
    if (!fix.latitude.isFinite ||
        !fix.longitude.isFinite ||
        fix.latitude < -90 ||
        fix.latitude > 90 ||
        fix.longitude < -180 ||
        fix.longitude > 180) {
      return;
    }
    final wasLive = state.hasLivePosition;
    final point = GeoPoint(fix.latitude, fix.longitude);
    final target = wasLive || state.manualSelection
        ? state.target
        : _nearestAvailable(state.snapshot, point);
    final distance = haversine(point.lat, point.lon, target.lat, target.lon);
    final targetChanged = target.name != state.target.name;
    final mode = !wasLive || targetChanged
        ? _modeForNewTarget(distance)
        : _modeWithHysteresis(state.mode, distance);
    state = state.copyWith(
      position: point,
      gpsPosition: point,
      locationStatus: LocationStatus.live,
      accuracy: fix.accuracy,
      target: target,
      mode: mode,
    );
  }

  void _dropLiveFix(LocationStatus status) {
    final center =
        campusCenterFor(state.snapshot, state.fallbackCampusId) ??
        campusCenterFor(state.snapshot, null);
    if (center == null) {
      state = state.copyWith(
        locationStatus: status,
        gpsPosition: null,
        accuracy: null,
      );
      return;
    }
    final target = state.manualSelection
        ? (_stationByName(state.snapshot, state.target.name) ??
              _nearestAvailable(state.snapshot, center.center))
        : _nearestAvailable(state.snapshot, center.center);
    final distance = haversine(
      center.center.lat,
      center.center.lon,
      target.lat,
      target.lon,
    );
    state = state.copyWith(
      locationStatus: status,
      position: center.center,
      target: target,
      gpsPosition: null,
      accuracy: null,
      mode: _modeForNewTarget(distance),
    );
  }

  Future<ApiActionResult> refreshCurrent() {
    final repository = ref.read(snapshotRepositoryProvider);
    if (state.snapshot.source == 'api' &&
        repository.apiBaseUrl.trim().isNotEmpty) {
      return refreshStation();
    }
    return refresh();
  }

  Future<ApiActionResult> refresh({bool silent = false}) async {
    final repository = ref.read(snapshotRepositoryProvider);
    if (repository.apiBaseUrl.trim().isEmpty) {
      return const ApiActionResult(false, '未配置数据服务，当前使用内置离线快照');
    }
    if (_fetching) return const ApiActionResult(false, '正在刷新，请稍候');
    _fetching = true;
    if (!silent) state = state.copyWith(refreshing: true);
    try {
      final next = await repository.fetchApi();
      if (next == null) {
        return const ApiActionResult(false, '无法连接数据服务，请检查网络后重试');
      }
      if (next.stations.isEmpty) {
        return const ApiActionResult(false, '数据服务返回了空快照，已保留原数据');
      }
      _applySnapshot(next);
      return ApiActionResult(true, '数据已更新 · ${formatAge(next.fetchedAt)}');
    } finally {
      _fetching = false;
      if (!silent) state = state.copyWith(refreshing: false);
    }
  }

  Future<ApiActionResult> refreshStation() async {
    final repository = ref.read(snapshotRepositoryProvider);
    if (repository.apiBaseUrl.trim().isEmpty) {
      return const ApiActionResult(false, '未配置数据服务，无法刷新单站');
    }
    if (_fetching) return const ApiActionResult(false, '正在刷新，请稍候');
    _fetching = true;
    state = state.copyWith(refreshing: true);
    final stationName = state.target.name;
    final previousObservedAt = state.target.observedAt;
    try {
      final started = await repository.requestStationRefresh(stationName);
      if (!started.ok) return started;
      for (var attempt = 0; attempt < 20; attempt++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        final next = await repository.fetchApi();
        if (next == null) continue;
        final target = _stationByName(next, stationName);
        if (target == null) continue;
        if (target.observedAt != previousObservedAt) {
          _applySnapshot(next, preferredTargetName: stationName);
          return ApiActionResult(true, '$stationName 的数据已刷新');
        }
      }
      return const ApiActionResult(false, '刷新仍在后台进行，请稍后下拉刷新');
    } finally {
      _fetching = false;
      state = state.copyWith(refreshing: false);
    }
  }

  void _applySnapshot(ChargerSnapshot next, {String? preferredTargetName}) {
    final preferredName = preferredTargetName ?? state.target.name;
    Station target;
    if (state.manualSelection || preferredTargetName != null) {
      target =
          _stationByName(next, preferredName) ??
          _nearestAvailable(next, state.position);
    } else {
      target = _nearestAvailable(next, state.position);
    }
    final distance = haversine(
      state.position.lat,
      state.position.lon,
      target.lat,
      target.lon,
    );
    final targetChanged = target.name != state.target.name;
    final mode = targetChanged
        ? _modeForNewTarget(distance)
        : _modeWithHysteresis(state.mode, distance);
    state = state.copyWith(snapshot: next, target: target, mode: mode);
  }
}

LocationStatus _statusFor(LocationAccess access) {
  return switch (access) {
    LocationAccess.granted => LocationStatus.live,
    LocationAccess.denied => LocationStatus.denied,
    LocationAccess.deniedForever => LocationStatus.deniedForever,
    LocationAccess.serviceDisabled => LocationStatus.serviceDisabled,
    LocationAccess.unavailable => LocationStatus.unavailable,
  };
}

Station? _stationByName(ChargerSnapshot snapshot, String name) {
  for (final station in snapshot.stations) {
    if (station.name == name) return station;
  }
  return null;
}

Station _nearestAvailable(ChargerSnapshot snapshot, GeoPoint from) {
  if (snapshot.stations.isEmpty) {
    throw StateError('snapshot has no stations');
  }
  final available = snapshot.stations
      .where((station) => station.free > 0)
      .toList(growable: false);
  final candidates = available.isNotEmpty ? available : snapshot.stations;
  var best = candidates.first;
  var bestDistance = haversine(from.lat, from.lon, best.lat, best.lon);
  for (final station in candidates.skip(1)) {
    final distance = haversine(from.lat, from.lon, station.lat, station.lon);
    if (distance < bestDistance) {
      best = station;
      bestDistance = distance;
    }
  }
  return best;
}

SceneMode _modeForNewTarget(double distance) {
  return distance < 25 ? SceneMode.topDown : SceneMode.threeD;
}

SceneMode _modeWithHysteresis(SceneMode current, double distance) {
  if (current == SceneMode.threeD && distance < 25) return SceneMode.topDown;
  if (current == SceneMode.topDown && distance > 40) return SceneMode.threeD;
  return current;
}
