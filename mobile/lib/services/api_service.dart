// lib/services/api_service.dart

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import '../config/api_config.dart';
import '../config/app_constants.dart';
import '../models/sensor_reading.dart';
import '../models/ml_prediction.dart';
import '../models/pump_command.dart';
import '../models/backend_alert.dart';

class ApiService {
  static const String _base = ApiConfig.baseUrl;
  static const Duration _timeout = Duration(seconds: 15);

  /// Standard headers including device authentication key for secure endpoints
  static Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    ApiConfig.deviceKeyHeader: ApiConfig.deviceKey,
  };

  static Future<SensorReading> getCurrentReading() async {
    final res = await http
        .get(
          Uri.parse('$_base${ApiConfig.currentReading}'),
          headers: _headers,
        )
        .timeout(_timeout);
    _checkStatus(res);
    return SensorReading.fromJson(json.decode(res.body) as Map<String, dynamic>);
  }

  static Future<List<SensorReading>> getHistoricalReadings(int days) async {
    final hours = days * 24;
    final url = '$_base${ApiConfig.historicalReadings}?hours=$hours';
    final res = await http
        .get(
          Uri.parse(url),
          headers: _headers,
        )
        .timeout(_timeout);
    _checkStatus(res);

    final data = json.decode(res.body);

    if (data is List) {
      return data
          .map((r) => SensorReading.fromJson(r as Map<String, dynamic>))
          .toList();
    }

    if (data is Map<String, dynamic> && data['readings'] is List) {
      return (data['readings'] as List)
          .map((r) => SensorReading.fromJson(r as Map<String, dynamic>))
          .toList();
    }

    return [];
  }

  static Future<List<BackendAlert>> getAlerts() async {
    final res = await http
        .get(
          Uri.parse('$_base${ApiConfig.alerts}'),
          headers: _headers,
        )
        .timeout(_timeout);
    _checkStatus(res);

    final data = json.decode(res.body);
    if (data is List) {
      return data
          .map((item) => BackendAlert.fromJson(item as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  static Future<MLPrediction> getLatestPrediction() async {
    final res = await http
        .get(
          Uri.parse('$_base${ApiConfig.latestPrediction}'),
          headers: _headers,
        )
        .timeout(_timeout);
    _checkStatus(res);
    return MLPrediction.fromJson(json.decode(res.body) as Map<String, dynamic>);
  }

  static Future<PumpCommandSendResult> sendPumpCommand(String command) async {
    final res = await http
        .post(
          Uri.parse('$_base${ApiConfig.pumpCommand}'),
          headers: _headers,
          body: json.encode({'command': command}),
        )
        .timeout(const Duration(seconds: AquaFlowConstants.commandPostTimeoutSec));

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception(_formatPumpApiError(res));
    }

    return PumpCommandSendResult.fromResponseBody(res.body);
  }

  static String _formatPumpApiError(http.Response res) {
    String? detail;
    try {
      final decoded = json.decode(res.body);
      if (decoded is Map<String, dynamic>) {
        detail = (decoded['message'] ?? decoded['error'])?.toString();
      }
    } catch (_) {
      // Non-JSON error body (e.g., Flask HTML 404/500)
    }

    if (detail != null && detail.trim().isNotEmpty) {
      return 'HTTP ${res.statusCode}: ${detail.trim()}';
    }

    final snippet = res.body.trim();
    if (snippet.isNotEmpty) {
      final clipped = snippet.substring(0, snippet.length.clamp(0, 160));
      return 'HTTP ${res.statusCode}: $clipped';
    }
    return 'HTTP ${res.statusCode}: Request failed';
  }

  static Future<PumpCommand> getLatestCommandStatus() async {
    final res = await http
        .get(
          Uri.parse('$_base${ApiConfig.latestCommand}'),
          headers: _headers,
        )
        .timeout(_timeout);
    _checkStatus(res);

    final data = json.decode(res.body);

    if (data is List && data.isNotEmpty) {
      return PumpCommand.fromJson(data.first as Map<String, dynamic>);
    }

    if (data is Map<String, dynamic>) {
      return PumpCommand.fromJson(data);
    }

    return PumpCommand.empty();
  }

  /// Returns the recent command queue from the same GET /commands endpoint
  /// used by [getLatestCommandStatus] (newest first on the live backend).
  /// Used by the relay confirmer to look up the status of the exact command
  /// the app queued, instead of assuming it is the first entry.
  static Future<List<PumpCommand>> getRecentCommands() async {
    final res = await http
        .get(
          Uri.parse('$_base${ApiConfig.latestCommand}'),
          headers: _headers,
        )
        .timeout(_timeout);
    _checkStatus(res);

    final data = json.decode(res.body);
    final List<dynamic> rawList;
    if (data is List) {
      rawList = data;
    } else if (data is Map<String, dynamic> && data['commands'] is List) {
      rawList = data['commands'] as List;
    } else if (data is Map<String, dynamic>) {
      rawList = [data];
    } else {
      rawList = const [];
    }

    return rawList
        .whereType<Map<String, dynamic>>()
        .map(PumpCommand.fromJson)
        .toList();
  }

  static Future<void> registerFcmToken(String token) async {
    try {
      final res = await http
          .post(
            Uri.parse('$_base${ApiConfig.registerFcm}'),
            headers: _headers,
            body: json.encode({
              'token': token,
              'fcm_token': token,
            }),
          )
          .timeout(_timeout);
      debugPrint('AquaFlow: FCM token registration response: ${res.statusCode} - ${res.body}');
    } catch (e) {
      debugPrint('AquaFlow: Failed to register FCM token: $e');
    }
  }

  static void _checkStatus(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception(
        'API Error ${res.statusCode}: ${res.body.substring(0, res.body.length.clamp(0, 200))}',
      );
    }
  }
}
