// API contract tests: every call the app makes to the Flask backend.
// Verifies the exact HTTP request (method, URL, headers, body) and that the
// live response shapes parse correctly. Runs the real ApiService code with
// http.runWithClient + MockClient, so no network is used.
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:aquaflow_mobile/config/api_config.dart';
import 'package:aquaflow_mobile/models/pump_command.dart';
import 'package:aquaflow_mobile/services/api_service.dart';

const _base = 'https://your-backend.example.com';

/// Runs [body] against a fake server that records the request and replies
/// with [reply] (encoded as JSON) and [status].
Future<(T, http.Request)> _call<T>(
  Future<T> Function() body,
  Object reply, {
  int status = 200,
}) async {
  late http.Request captured;
  final client = MockClient((req) async {
    captured = req;
    return http.Response(jsonEncode(reply), status);
  });
  final result = await http.runWithClient(body, () => client);
  return (result, captured);
}

void _expectStandardHeaders(http.Request req) {
  expect(req.headers['Content-Type'], startsWith('application/json'));
  expect(req.headers[ApiConfig.deviceKeyHeader], ApiConfig.deviceKey);
}

void main() {
  test('base URL is the live Render backend', () {
    expect(ApiConfig.baseUrl, _base);
  });

  group('Dashboard: GET /readings/latest', () {
    test('request and live response shape', () async {
      final (r, req) = await _call(ApiService.getCurrentReading, {
        'anomaly_flag': 0, 'anomaly_score': 0.0196, 'fault_rule_match': false,
        'id': 30132, 'predicted_level': 54.93, 'pump_status': 0, 'tds': 280.0,
        'temperature': 0.0, 'timestamp': '2026-12-14T19:36:01', 'turbidity': 0.75,
        'water_level': 55.0, 'weak_label': 'clean_reference',
      });
      expect(req.method, 'GET');
      expect(req.url.toString(), '$_base/readings/latest');
      _expectStandardHeaders(req);
      expect(r.id, 30132);
      expect(r.waterLevelPercent, 55.0);
      expect(r.tdsPpm, 280.0);
      expect(r.turbidityNtu, 0.75);
      expect(r.temperatureCelsius, 0.0);
      expect(r.pumpState, isFalse);
      // Server sends UTC without a zone; the app shows it in local time.
      expect(r.timestamp, DateTime.utc(2026, 12, 14, 19, 36, 1).toLocal());
    });

    test('pump_status 1 means the relay is ON', () async {
      final (r, _) = await _call(ApiService.getCurrentReading, {
        'id': 1, 'timestamp': '2026-12-15T19:00:00', 'water_level': 40,
        'tds': 250, 'turbidity': 1, 'pump_status': 1,
      });
      expect(r.pumpState, isTrue);
    });
  });

  group('Quality & History: GET /readings/history', () {
    test('7 days -> ?hours=168; list response', () async {
      final (list, req) = await _call(() => ApiService.getHistoricalReadings(7), [
        {'id': 1, 'timestamp': '2026-12-14T17:23:05', 'water_level': 55.0, 'tds': 280.0,
         'turbidity': 0.8, 'pump_status': 0},
        {'id': 2, 'timestamp': '2026-12-14T19:36:01', 'water_level': 54.0, 'tds': 281.0,
         'turbidity': 0.7, 'pump_status': 1},
      ]);
      expect(req.method, 'GET');
      expect(req.url.toString(), '$_base/readings/history?hours=168');
      _expectStandardHeaders(req);
      expect(list.length, 2);
      expect(list.last.pumpState, isTrue);
    });

    test('1 day -> ?hours=24; {readings: [...]} wrapper also accepted', () async {
      final (list, req) = await _call(() => ApiService.getHistoricalReadings(1), {
        'readings': [
          {'id': 3, 'timestamp': '2026-12-15T10:00:00', 'water_level': 50, 'tds': 300,
           'turbidity': 1.0, 'pump_status': 0},
        ],
      });
      expect(req.url.toString(), '$_base/readings/history?hours=24');
      expect(list.single.id, 3);
    });
  });

  group('Predictions: GET /predictions', () {
    test('request and live response shape', () async {
      final (p, req) = await _call(ApiService.getLatestPrediction, {
        'hours_until_empty': 1.59, 'minutes_until_empty': 95,
        'recommended_pump_time': 'When level is low', 'usage_rate_per_hour': 34.667,
        'anomaly_detected': false, 'anomaly_message': null, 'prediction': 'Normal',
        'model_metrics': {'mae': 0.42, 'model_version': 'AquaFlow-LSTM-v2 (Hardware Trained)'},
      });
      expect(req.method, 'GET');
      expect(req.url.toString(), '$_base/predictions');
      _expectStandardHeaders(req);
      expect(p.hoursUntilEmpty, 1.59);
      expect(p.minutesUntilEmpty, 95);
      expect(p.pumpOnRecommendationTime, 'When level is low');
      expect(p.usageRatePercentPerHour, closeTo(34.667, 0.001));
      expect(p.anomalyDetected, isFalse);
      expect(p.modelMae, 0.42);
      expect(p.isSensorDataStale, isFalse);
    });

    test('null values stay null: the tank level is never shown as hours', () async {
      // Trimmed from the live response of 20 Dec 2026 (ESP32 offline).
      final (p, _) = await _call(ApiService.getLatestPrediction, {
        'current_level': 89.46, 'hours_until_empty': null, 'tank_empty_in_hours': null,
        'usage_rate_per_hour': null, 'recommended_pump_time': null,
        'estimated_fill_duration_minutes': 0, 'anomaly_detected': true,
        'model_metrics': {'mae': null, 'rmse': 0.737},
        'stale': true, 'reading_timestamp': '2026-12-17T07:31:13',
      });
      expect(p.hoursUntilEmpty, isNull);
      expect(p.minutesUntilEmpty, isNull);
      expect(p.timeUntilEmptyFormatted, 'No estimate available');
      expect(p.usageRatePercentPerHour, isNull);
      expect(p.pumpOnRecommendationTime, isNull);
      expect(p.estimatedFillDurationMinutes, 0);
      expect(p.modelMae, isNull);
      expect(p.isSensorDataStale, isTrue);
      expect(p.readingTimestamp, DateTime.utc(2026, 12, 17, 7, 31, 13).toLocal());
    });

    test('hours and minutes are derived from each other when one is missing', () async {
      final (a, _) = await _call(ApiService.getLatestPrediction, {'hours_until_empty': 1.5});
      expect(a.minutesUntilEmpty, 90);
      final (b, _) = await _call(ApiService.getLatestPrediction, {'minutes_until_empty': 90});
      expect(b.hoursUntilEmpty, 1.5);
      expect(b.estimatedFillDurationMinutes, isNull);
    });
  });

  group('Alerts & notifications: GET /alerts', () {
    test('request and alert row shape', () async {
      final (list, req) = await _call(ApiService.getAlerts, [
        {'id': 101, 'alert_type': 'TDS_HIGH', 'message': 'TDS high', 'severity': 'critical',
         'reading_id': 30132, 'is_read': 0, 'resolved': 0, 'tds': 640.0, 'turbidity': 1.2,
         'water_level': 55.0, 'temperature': 24.0, 'timestamp': '2026-12-15T10:00:00'},
      ]);
      expect(req.method, 'GET');
      expect(req.url.toString(), '$_base/alerts');
      _expectStandardHeaders(req);
      expect(list.single.alertType, 'TDS_HIGH');
      expect(list.single.tds, 640.0);
    });
  });

  group('Pump relay: POST /command', () {
    for (final cmd in ['ON', 'OFF']) {
      test('sends {"command":"$cmd"} with JSON + device-key headers', () async {
        final (result, req) = await _call(
          () => ApiService.sendPumpCommand(cmd),
          {'id': 60010, 'command': cmd, 'status': 'accepted'},
          status: 201,
        );
        expect(req.method, 'POST');
        expect(req.url.toString(), '$_base/command');
        _expectStandardHeaders(req);
        expect(jsonDecode(req.body), {'command': cmd});
        expect(result.commandId, 60010);
        expect(result.status, PumpCommandStatus.accepted);
      });
    }

    test('non-2xx replies surface the backend error message', () async {
      final client = MockClient((_) async =>
          http.Response(jsonEncode({'error': 'Invalid device key'}), 401));
      expect(
        () => http.runWithClient(() => ApiService.sendPumpCommand('ON'), () => client),
        throwsA(isA<Exception>().having(
            (e) => e.toString(), 'message', contains('HTTP 401: Invalid device key'))),
      );
    });
  });

  group('Pump relay confirmation: GET /commands', () {
    final liveShape = [
      {'ack_mismatch': false, 'ack_status': 'relay_confirmed',
       'acked_at': '2026-12-15T19:00:06', 'executed_pump_status': 0,
       'command': 'OFF', 'emergency': 0, 'id': 60011, 'response_time_ms': 850,
       'source': 'api', 'status': 'executed', 'timestamp': '2026-12-15T19:00:05'},
      {'ack_mismatch': false, 'ack_status': 'relay_not_confirmed',
       'acked_at': null, 'executed_pump_status': null,
       'command': 'ON', 'emergency': 0, 'id': 60009, 'response_time_ms': 0,
       'source': 'api', 'status': 'expired', 'timestamp': '2026-12-14T19:26:02'},
    ];

    test('getRecentCommands reads the whole list (newest first)', () async {
      final (list, req) = await _call(ApiService.getRecentCommands, liveShape);
      expect(req.method, 'GET');
      expect(req.url.toString(), '$_base/commands');
      _expectStandardHeaders(req);
      expect(list.map((c) => c.commandId), [60011, 60009]);
      expect(list.first.status, PumpCommandStatus.executed);
      expect(list.first.relayConfirmed, isTrue);
      expect(list.last.relayConfirmed, isFalse);
      expect(list.first.responseTimeSeconds, 1);
      expect(list.last.status, PumpCommandStatus.expired);
    });

    test('getLatestCommandStatus returns the newest command', () async {
      final (latest, _) = await _call(ApiService.getLatestCommandStatus, liveShape);
      expect(latest.commandId, 60011);
      expect(latest.command, 'OFF');
    });
  });

  group('Push notifications: POST /fcm-token', () {
    test('registers the token under both accepted keys', () async {
      final (_, req) = await _call(
        () => ApiService.registerFcmToken('device-token-123'),
        {'message': 'FCM token registered', 'success': true},
        status: 201,
      );
      expect(req.method, 'POST');
      expect(req.url.toString(), '$_base/fcm-token');
      _expectStandardHeaders(req);
      expect(jsonDecode(req.body), {'token': 'device-token-123', 'fcm_token': 'device-token-123'});
    });
  });

  test('HTTP errors on read endpoints throw (providers fall back gracefully)', () async {
    final client = MockClient((_) async => http.Response('<html>502</html>', 502));
    expect(
      () => http.runWithClient(ApiService.getCurrentReading, () => client),
      throwsA(isA<Exception>().having((e) => e.toString(), 'msg', contains('API Error 502'))),
    );
  });
}
