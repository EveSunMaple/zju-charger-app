import 'geo.dart';
import '../models/snapshot.dart';

int soonPortCount(Station station) {
  var count = station.float;
  for (final device in station.devices) {
    if (device.offline) continue;
    for (final port in device.ports) {
      if (port.kind == PortKind.busy &&
          port.power != null &&
          port.power!.w < 40) {
        count++;
      }
    }
  }
  return count;
}

List<Port> visiblePorts(Station station, {int limit = 14}) {
  final ports = <Port>[];
  for (final device in station.devices) {
    if (device.offline) continue;
    for (final port in device.ports) {
      ports.add(port);
      if (ports.length >= limit) return ports;
    }
  }
  return ports;
}

class CampusCenter {
  const CampusCenter({
    required this.id,
    required this.name,
    required this.center,
    required this.stationCount,
  });

  final int id;
  final String name;
  final GeoPoint center;
  final int stationCount;
}

List<CampusCenter> campusCenters(ChargerSnapshot snapshot) {
  final groups = <int, List<Station>>{};
  for (final station in snapshot.stations) {
    groups.putIfAbsent(station.campusId, () => []).add(station);
  }
  final result = <CampusCenter>[];
  for (final entry in groups.entries) {
    final stations = entry.value;
    final lat =
        stations.fold<double>(0, (sum, item) => sum + item.lat) /
        stations.length;
    final lon =
        stations.fold<double>(0, (sum, item) => sum + item.lon) /
        stations.length;
    result.add(
      CampusCenter(
        id: entry.key,
        name: stations.first.campusName.isEmpty
            ? '校区 ${entry.key}'
            : stations.first.campusName,
        center: GeoPoint(lat, lon),
        stationCount: stations.length,
      ),
    );
  }
  result.sort((a, b) => a.id.compareTo(b.id));
  return result;
}

CampusCenter? campusCenterFor(ChargerSnapshot snapshot, int? campusId) {
  final centers = campusCenters(snapshot);
  if (centers.isEmpty) return null;
  for (final center in centers) {
    if (center.id == campusId) return center;
  }
  return centers.reduce((a, b) => a.stationCount >= b.stationCount ? a : b);
}

GeoPoint snapshotCenter(ChargerSnapshot snapshot) {
  final center = campusCenterFor(snapshot, null);
  if (center != null) return center.center;
  if (snapshot.stations.isEmpty) return const GeoPoint(30.3055, 120.08954);
  final lat =
      snapshot.stations.fold<double>(0, (sum, station) => sum + station.lat) /
      snapshot.stations.length;
  final lon =
      snapshot.stations.fold<double>(0, (sum, station) => sum + station.lon) /
      snapshot.stations.length;
  return GeoPoint(lat, lon);
}
