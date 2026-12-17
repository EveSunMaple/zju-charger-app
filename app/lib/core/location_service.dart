import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';

import 'coordinates.dart';

enum LocationAccess {
  granted,
  denied,
  deniedForever,
  serviceDisabled,
  unavailable,
}

/// A live GPS fix already converted to the GCJ-02 coordinate system.
class UserLocation {
  const UserLocation({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.timestamp,
  });

  final double latitude;
  final double longitude;
  final double? accuracy;
  final DateTime timestamp;
}

abstract class LocationService {
  bool get isSupported;

  Future<LocationAccess> ensureAccess({bool requestPermission = true});

  Future<UserLocation?> current();

  Stream<UserLocation> watch();

  Stream<double> get heading;

  Future<bool> openAppSettings();

  Future<bool> openLocationSettings();
}

class UnavailableLocationService implements LocationService {
  const UnavailableLocationService();

  @override
  bool get isSupported => false;

  @override
  Future<LocationAccess> ensureAccess({bool requestPermission = true}) async =>
      LocationAccess.unavailable;

  @override
  Future<UserLocation?> current() async => null;

  @override
  Stream<UserLocation> watch() => const Stream<UserLocation>.empty();

  @override
  Stream<double> get heading => const Stream<double>.empty();

  @override
  Future<bool> openAppSettings() async => false;

  @override
  Future<bool> openLocationSettings() async => false;
}

class DeviceLocationService implements LocationService {
  const DeviceLocationService();

  @override
  bool get isSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  Future<LocationAccess> ensureAccess({bool requestPermission = true}) async {
    if (!isSupported) return LocationAccess.unavailable;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return LocationAccess.serviceDisabled;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied && requestPermission) {
        permission = await Geolocator.requestPermission();
      }
      return switch (permission) {
        LocationPermission.always ||
        LocationPermission.whileInUse => LocationAccess.granted,
        LocationPermission.deniedForever => LocationAccess.deniedForever,
        LocationPermission.denied => LocationAccess.denied,
        LocationPermission.unableToDetermine => LocationAccess.unavailable,
      };
    } on LocationServiceDisabledException {
      return LocationAccess.serviceDisabled;
    } catch (_) {
      return LocationAccess.unavailable;
    }
  }

  @override
  Future<UserLocation?> current() async {
    if (!isSupported) return null;
    try {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null &&
          DateTime.now().difference(last.timestamp).abs() <
              const Duration(minutes: 2)) {
        return _fromPosition(last);
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      return _fromPosition(position);
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<UserLocation> watch() {
    if (!isSupported) return const Stream<UserLocation>.empty();
    return Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
      ),
    ).map(_fromPosition);
  }

  @override
  Stream<double> get heading {
    if (!isSupported) return const Stream<double>.empty();
    try {
      final events = FlutterCompass.events;
      if (events == null) return const Stream<double>.empty();
      return events
          .map((event) => event.heading)
          .where((value) => value != null)
          .cast<double>()
          .map((value) => (value % 360 + 360) % 360);
    } catch (_) {
      return const Stream<double>.empty();
    }
  }

  @override
  Future<bool> openAppSettings() async {
    if (!isSupported) return false;
    try {
      return await Geolocator.openAppSettings();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openLocationSettings() async {
    if (!isSupported) return false;
    try {
      return await Geolocator.openLocationSettings();
    } catch (_) {
      return false;
    }
  }

  UserLocation _fromPosition(Position position) {
    final converted = wgs84ToGcj02(position.latitude, position.longitude);
    return UserLocation(
      latitude: converted.lat,
      longitude: converted.lon,
      accuracy: position.accuracy.isFinite && position.accuracy > 0
          ? position.accuracy
          : null,
      timestamp: position.timestamp,
    );
  }
}
