import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/local_store.dart';
import 'core/location_service.dart';
import 'data/snapshot_repository.dart';
import 'state/app_state.dart';
import 'state/preferences_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const apiBaseUrl = String.fromEnvironment('API_BASE_URL');
  final repository = SnapshotRepository(apiBaseUrl: apiBaseUrl);
  final localStore = await LocalStore.load();
  // Show the bundled snapshot immediately; HomePage refreshes live data and
  // initializes push/location asynchronously after the first frame.
  final snapshot = await repository.loadAsset();
  runApp(
    ProviderScope(
      overrides: [
        snapshotProvider.overrideWithValue(snapshot),
        snapshotRepositoryProvider.overrideWithValue(repository),
        localStoreProvider.overrideWithValue(localStore),
        locationServiceProvider.overrideWithValue(
          const DeviceLocationService(),
        ),
      ],
      child: const ZjuChargerApp(),
    ),
  );
}
