import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../models/snapshot.dart';

class SnapshotRepository {
  SnapshotRepository({this.apiBaseUrl = '', http.Client? client})
    : _client = client ?? http.Client();

  static const assetPath = 'assets/data/snapshot.json';

  final String apiBaseUrl;
  final http.Client _client;
  String? _etag;
  ChargerSnapshot? _cached;

  String get _base => apiBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Future<ChargerSnapshot?> fetchApi() async {
    if (_base.isEmpty) return null;
    try {
      final headers = <String, String>{};
      if (_etag != null && _cached != null) {
        headers['If-None-Match'] = _etag!;
      }
      final response = await _client
          .get(Uri.parse('$_base/v1/snapshot'), headers: headers)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 304 && _cached != null) {
        return _cached;
      }
      if (response.statusCode != 200) return null;
      final decoded =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final snapshot = ChargerSnapshot.fromJson(decoded, source: 'api');
      _cached = snapshot;
      _etag = response.headers['etag'];
      return snapshot;
    } catch (_) {
      return null;
    }
  }

  Future<ChargerSnapshot> loadAsset() async {
    final raw = await rootBundle.loadString(assetPath);
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return ChargerSnapshot.fromJson(json);
  }

  Future<ChargerSnapshot> load() async {
    final remote = await fetchApi();
    if (remote != null) return remote;
    return loadAsset();
  }

  Future<ApiActionResult> requestStationRefresh(String name) async {
    if (_base.isEmpty) {
      return const ApiActionResult(false, '未配置数据服务');
    }
    try {
      final response = await _client
          .post(
            Uri.parse(
              '$_base/v1/stations/${Uri.encodeComponent(name)}/refresh',
            ),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 202) {
        return const ApiActionResult(true, '已开始刷新该站点');
      }
      var message = response.statusCode == 404
          ? '站点不存在，可能已下线'
          : response.statusCode == 429
          ? '刷新过于频繁，请稍后再试'
          : '刷新请求失败（${response.statusCode}）';
      try {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map && decoded['detail'] is String) {
          message = decoded['detail'] as String;
        }
      } catch (_) {
        // Keep the status-based fallback message.
      }
      return ApiActionResult(false, message);
    } catch (_) {
      return const ApiActionResult(false, '无法连接数据服务');
    }
  }

  Future<bool> registerDevice({
    required String deviceId,
    required String platform,
    required String pushToken,
    required Set<String> stationNames,
  }) async {
    if (_base.isEmpty || pushToken.isEmpty) return false;
    try {
      final response = await _client
          .put(
            Uri.parse('$_base/v1/devices/${Uri.encodeComponent(deviceId)}'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'platform': platform,
              'push_token': pushToken,
              'station_names': stationNames.toList()..sort(),
            }),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}

class ApiActionResult {
  const ApiActionResult(this.ok, this.message);

  final bool ok;
  final String message;
}
