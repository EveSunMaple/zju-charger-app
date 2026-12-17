import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zju_charger/core/coordinates.dart';
import 'package:zju_charger/core/geo.dart';
import 'package:zju_charger/core/local_store.dart';
import 'package:zju_charger/core/location_service.dart';
import 'package:zju_charger/core/push_service.dart';
import 'package:zju_charger/core/station_metrics.dart';
import 'package:zju_charger/core/theme.dart';
import 'package:zju_charger/data/snapshot_repository.dart';
import 'package:zju_charger/features/home/home_page.dart';
import 'package:zju_charger/features/home/scene_model.dart';
import 'package:zju_charger/models/snapshot.dart';
import 'package:zju_charger/state/app_state.dart';
import 'package:zju_charger/state/preferences_state.dart';

String _snapshotJson() => File('assets/data/snapshot.json').readAsStringSync();

ChargerSnapshot _loadSnapshot() => ChargerSnapshot.fromJson(
  jsonDecode(_snapshotJson()) as Map<String, dynamic>,
);

UserLocation _fixAt(
  Station station, {
  double distance = 0,
  double bearing = 0,
  double accuracy = 6,
}) {
  final point = destPoint(station.lat, station.lon, bearing, distance);
  return UserLocation(
    latitude: point.lat,
    longitude: point.lon,
    accuracy: accuracy,
    timestamp: DateTime.now().toUtc(),
  );
}

double _nearestAvailableDistance(ChargerSnapshot snapshot, GeoPoint center) {
  final available = snapshot.stations.where((station) => station.free > 0);
  return available
      .map(
        (station) =>
            haversine(center.lat, center.lon, station.lat, station.lon),
      )
      .reduce((a, b) => a < b ? a : b);
}

class _FakeLocationService implements LocationService {
  _FakeLocationService({this.access = LocationAccess.granted, this.initial});

  LocationAccess access;
  UserLocation? initial;
  final StreamController<UserLocation> positions =
      StreamController<UserLocation>.broadcast();
  final StreamController<double> headings =
      StreamController<double>.broadcast();
  int accessCalls = 0;
  bool? lastRequestPermission;
  int appSettingsCalls = 0;
  int locationSettingsCalls = 0;

  @override
  bool get isSupported => true;

  @override
  Future<LocationAccess> ensureAccess({bool requestPermission = true}) async {
    accessCalls++;
    lastRequestPermission = requestPermission;
    return access;
  }

  @override
  Future<UserLocation?> current() async => initial;

  @override
  Stream<UserLocation> watch() => positions.stream;

  @override
  Stream<double> get heading => headings.stream;

  @override
  Future<bool> openAppSettings() async {
    appSettingsCalls++;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    locationSettingsCalls++;
    return true;
  }

  void emit(UserLocation fix) => positions.add(fix);

  void emitHeading(double value) => headings.add(value);

  Future<void> dispose() async {
    await positions.close();
    await headings.close();
  }
}

ProviderContainer _makeContainer(
  ChargerSnapshot snapshot, {
  _FakeLocationService? location,
  LocalStore? store,
  SnapshotRepository? repository,
  PushService? pushService,
}) {
  return ProviderContainer(
    overrides: [
      snapshotProvider.overrideWithValue(snapshot),
      snapshotRepositoryProvider.overrideWithValue(
        repository ?? SnapshotRepository(),
      ),
      localStoreProvider.overrideWithValue(store ?? LocalStore.memory()),
      if (location != null) locationServiceProvider.overrideWithValue(location),
      if (pushService != null)
        pushServiceProvider.overrideWithValue(pushService),
    ],
  );
}

Future<void> _pumpHome(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: AppTheme.light(), home: const HomePage()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
  await tester.pump(const Duration(milliseconds: 20));
}

void main() {
  test('WGS-84 phone coordinates are converted to GCJ-02', () {
    final converted = wgs84ToGcj02(39.908823, 116.397470);
    expect(converted.lat, closeTo(39.9102265, 0.000001));
    expect(converted.lon, closeTo(116.4037136, 0.000001));

    final hangzhou = wgs84ToGcj02(30.298436, 120.078791);
    expect(hangzhou.lat, closeTo(30.2961602, 0.000001));
    expect(hangzhou.lon, closeTo(120.0836113, 0.000001));

    final outsideChina = wgs84ToGcj02(48.8566, 2.3522);
    expect(outsideChina.lat, 48.8566);
    expect(outsideChina.lon, 2.3522);
  });

  test('snapshot parses Beijing timestamps and keeps counts consistent', () {
    final snapshot = _loadSnapshot();
    expect(snapshot.stations.length, snapshot.stationCount);
    expect(snapshot.stations.length, 35);
    expect(snapshot.portTotal, 1608);
    expect(
      snapshot.portTotal,
      snapshot.stations.fold<int>(0, (sum, station) => sum + station.total),
    );
    // 14:32:25 in Beijing is 06:32:25 UTC regardless of the phone timezone.
    expect(snapshot.fetchedAt.toUtc(), DateTime.utc(2026, 12, 17, 6, 32, 25));

    final station = snapshot.stations.firstWhere(
      (item) => item.name == '紫金港玉湖',
    );
    expect(station.ports.length, station.total);
    expect(
      station.ports.where((port) => port.kind == PortKind.free).length,
      station.free,
    );
    expect(station.observedAt, isNotNull);
  });

  test('scene model mirrors the station port layout', () {
    final snapshot = _loadSnapshot();
    final station = snapshot.stations.firstWhere(
      (item) => item.name == '紫金港玉湖',
    );
    final model = buildSceneModel(station);
    expect(model.ports.length, station.ports.length);
    expect(model.freePortNumbers.length, station.free);
    expect(
      model.liveDevices,
      station.devices.where((device) => !device.offline).length,
    );
    expect(model.modelWidth, greaterThan(0));
    expect(model.modelHeight, greaterThan(0));
  });

  test(
    'live position auto-selects nearest free station and applies hysteresis',
    () async {
      final snapshot = _loadSnapshot();
      final station = snapshot.stations.firstWhere(
        (item) => item.name == '紫金港玉湖' && item.free > 0,
      );
      final fake = _FakeLocationService(initial: _fixAt(station));
      final container = _makeContainer(snapshot, location: fake);
      addTearDown(fake.dispose);
      addTearDown(container.dispose);

      final notifier = container.read(appStateProvider.notifier);
      expect(await notifier.locate(), isTrue);
      var state = container.read(appStateProvider);
      expect(state.hasLivePosition, isTrue);
      expect(state.locationStatus, LocationStatus.live);
      expect(state.target.name, station.name);
      expect(state.distanceToTarget, lessThan(0.01));
      expect(state.mode, SceneMode.topDown);

      fake.emit(_fixAt(station, distance: 30, accuracy: 4));
      await pumpEventQueue();
      state = container.read(appStateProvider);
      expect(state.distanceToTarget, closeTo(30, 1));
      expect(state.mode, SceneMode.topDown, reason: '30m stays in top-down');

      fake.emit(_fixAt(station, distance: 50));
      await pumpEventQueue();
      expect(container.read(appStateProvider).mode, SceneMode.threeD);

      fake.emit(_fixAt(station, distance: 20));
      await pumpEventQueue();
      expect(container.read(appStateProvider).mode, SceneMode.topDown);

      fake.emitHeading(90);
      await pumpEventQueue();
      final updated = container.read(appStateProvider);
      expect(updated.heading, 90);
      expect(
        updated.relativeBearing,
        closeTo((updated.bearingToTarget - 90 + 360) % 360, 0.01),
      );
    },
  );

  test(
    'denied permission falls back to campus centre and skips full stations',
    () async {
      final snapshot = _loadSnapshot();
      final fake = _FakeLocationService(access: LocationAccess.denied);
      final store = LocalStore.memory();
      final container = _makeContainer(snapshot, location: fake, store: store);
      addTearDown(fake.dispose);
      addTearDown(container.dispose);

      final notifier = container.read(appStateProvider.notifier);
      expect(await notifier.locate(), isFalse);
      var state = container.read(appStateProvider);
      expect(state.hasLivePosition, isFalse);
      expect(state.locationStatus, LocationStatus.denied);
      expect(state.fallbackCampusName, '紫金港校区');
      expect(
        state.distanceToTarget,
        closeTo(_nearestAvailableDistance(snapshot, state.myPosition), 0.01),
      );

      final centers = campusCenters(snapshot);
      final yuquan = centers.firstWhere((center) => center.name == '玉泉校区');
      await notifier.selectFallbackCampus(yuquan.id);
      state = container.read(appStateProvider);
      expect(state.fallbackCampusId, yuquan.id);
      expect(state.myPosition.lat, yuquan.center.lat);
      expect(state.target.free, greaterThan(0));
      expect(
        state.distanceToTarget,
        closeTo(_nearestAvailableDistance(snapshot, yuquan.center), 0.01),
      );
      expect(store.preferredCampusId, yuquan.id);
    },
  );

  test('re-locating after system settings does not prompt again', () async {
    final snapshot = _loadSnapshot();
    final fake = _FakeLocationService(access: LocationAccess.deniedForever);
    final container = _makeContainer(snapshot, location: fake);
    addTearDown(fake.dispose);
    addTearDown(container.dispose);

    final notifier = container.read(appStateProvider.notifier);
    expect(await notifier.locate(requestPermission: false), isFalse);
    expect(fake.lastRequestPermission, isFalse);
    expect(
      container.read(appStateProvider).locationStatus,
      LocationStatus.deniedForever,
    );
  });

  test(
    'repository revalidates snapshot with ETag and reuses cached data',
    () async {
      var calls = 0;
      String? conditionalHeader;
      final client = MockClient((request) async {
        calls++;
        conditionalHeader = request.headers['if-none-match'];
        if (calls == 1) {
          return http.Response(
            _snapshotJson(),
            200,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'etag': '"snapshot-v1"',
            },
          );
        }
        return http.Response('', 304, headers: {'etag': '"snapshot-v1"'});
      });
      final repository = SnapshotRepository(
        apiBaseUrl: 'https://charger.example.test/',
        client: client,
      );

      final first = await repository.fetchApi();
      expect(first, isNotNull);
      expect(first!.source, 'api');
      expect(conditionalHeader, isNull);

      final second = await repository.fetchApi();
      expect(identical(second, first), isTrue);
      expect(conditionalHeader, '"snapshot-v1"');
    },
  );

  test('station refresh exposes server cooldown message', () async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({'detail': '冷却中，请 25s 后再试'}),
        429,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final repository = SnapshotRepository(
      apiBaseUrl: 'https://charger.example.test',
      client: client,
    );
    final result = await repository.requestStationRefresh('紫金港玉湖');
    expect(result.ok, isFalse);
    expect(result.message, '冷却中，请 25s 后再试');
  });

  test('local store persists favorites and reminders in memory', () async {
    final store = LocalStore.memory();
    expect(await store.toggleFavorite('A'), isTrue);
    expect(await store.toggleReminder('A'), isTrue);
    expect(store.favorites, contains('A'));
    expect(store.reminders, contains('A'));
    expect(await store.toggleFavorite('A'), isFalse);
    expect(store.favorites, isNot(contains('A')));
  });

  testWidgets('notification tap selects the station', (tester) async {
    final snapshot = _loadSnapshot();
    final pushService = PushService();
    final container = _makeContainer(snapshot, pushService: pushService);
    addTearDown(container.dispose);
    await tester.binding.setSurfaceSize(const Size(402, 874));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await _pumpHome(tester, container);
    pushService.openedStation.value = '紫金港医学院南侧';
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(appStateProvider).target.name, '紫金港医学院南侧');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('home fits a 375px screen without overflow', (tester) async {
    final snapshot = _loadSnapshot();
    final fake = _FakeLocationService(access: LocationAccess.unavailable);
    addTearDown(fake.dispose);
    await tester.binding.setSurfaceSize(const Size(375, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          snapshotProvider.overrideWithValue(snapshot),
          locationServiceProvider.overrideWithValue(fake),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const HomePage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump(const Duration(milliseconds: 30));
    expect(tester.takeException(), isNull);
    expect(find.text('暂时无法获取当前位置'), findsOneWidget);

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -700),
    );
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('settings sheet replaces the demo controls', (tester) async {
    final snapshot = _loadSnapshot();
    await tester.binding.setSurfaceSize(const Size(402, 874));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [snapshotProvider.overrideWithValue(snapshot)],
        child: MaterialApp(theme: AppTheme.light(), home: const HomePage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(tester.takeException(), isNull);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('定位与数据'), findsOneWidget);
    expect(find.text('未定位时的距离基准'), findsOneWidget);
    expect(find.text('重新获取完整快照'), findsOneWidget);
    expect(find.text('演示控制'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('station search filters and selects a destination', (
    tester,
  ) async {
    final snapshot = _loadSnapshot();
    final container = _makeContainer(snapshot);
    addTearDown(container.dispose);
    await tester.binding.setSurfaceSize(const Size(402, 874));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await _pumpHome(tester, container);
    await tester.tap(find.byTooltip('搜索全部站点'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('全部站点'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '玉湖');
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('紫金港玉湖'),
      ),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), '不存在的站点xyz');
    await tester.pump();
    expect(find.text('没有匹配的站点'), findsOneWidget);
    await tester.tap(find.text('清除筛选'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '玉湖');
    await tester.pump();

    await tester.tap(
      find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.text('紫金港玉湖'),
          )
          .first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final state = container.read(appStateProvider);
    expect(state.target.name, '紫金港玉湖');
    expect(state.manualSelection, isTrue);
    expect(find.text('全部站点'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('live location switches to 2D and the compass follows heading', (
    tester,
  ) async {
    final snapshot = _loadSnapshot();
    final station = snapshot.stations.firstWhere(
      (item) => item.name == '紫金港玉湖' && item.free > 0,
    );
    final fake = _FakeLocationService(initial: _fixAt(station, accuracy: 4));
    final container = _makeContainer(snapshot, location: fake);
    addTearDown(fake.dispose);
    addTearDown(container.dispose);
    await tester.binding.setSurfaceSize(const Size(402, 874));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await _pumpHome(tester, container);
    var state = container.read(appStateProvider);
    expect(state.hasLivePosition, isTrue);
    expect(state.mode, SceneMode.topDown);
    expect(state.locationLabel, '已定位 ±4m');

    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text('2D 俯视 · 精密导航'), findsWidgets);
    expect(find.text('打开地图精确导航'), findsOneWidget);
    expect(find.text('按箭头方向前进 · 以正北为基准'), findsOneWidget);
    expect(tester.takeException(), isNull);

    fake.emitHeading(90);
    await tester.pump();
    state = container.read(appStateProvider);
    expect(state.heading, 90);
    expect(find.text('按箭头方向前进 · 已对齐手机朝向'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
