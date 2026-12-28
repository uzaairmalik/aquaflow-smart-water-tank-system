import 'dart:convert';
import 'dart:async';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../models/sensor_reading.dart';
import '../models/prediction.dart';
import '../models/alert.dart';
import '../models/pump_command.dart';

class ApiException implements Exception {
  final String message;
  final int? statusCode;

  ApiException(this.message, [this.statusCode]);

  @override
  String toString() => message;
}

class ApiService {
  final http.Client _client;
  String? _deviceId;

  ApiService({http.Client? client}) : _client = client ?? http.Client();

  void setDeviceId(String id) => _deviceId = id;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (ApiConfig.apiKey.isNotEmpty) 'X-API-Key': ApiConfig.apiKey,
        if (_deviceId != null) 'X-Device-ID': _deviceId!,
      };

  Future<T> _executeWithRetry<T>(
    Future<T> Function() request,
    int retries,
  ) async {
    int attempts = 0;
    while (attempts < retries) {
      try {
        return await request();
      } catch (e) {
        attempts++;
        if (attempts >= retries) rethrow;
        await Future.delayed(Duration(seconds: attempts * 2));
      }
    }
    throw ApiException('Failed after $retries attempts');
  }

  Future<SensorReading> getCurrentReading() async {
    return _executeWithRetry(() async {
      final response = await _client
          .get(
            Uri.parse('${ApiConfig.baseUrl}${ApiConfig.currentEndpoint}'),
            headers: _headers,
          )
          .timeout(ApiConfig.timeout);

      if (response.statusCode == 200) {
        return SensorReading.fromJson(jsonDecode(response.body));
      }
      throw ApiException('Server error', response.statusCode);
    }, ApiConfig.maxRetries);
  }

  Future<List<SensorReading>> getHistory({int days = 7}) async {
    return _executeWithRetry(() async {
      final response = await _client
          .get(
            Uri.parse('${ApiConfig.baseUrl}${ApiConfig.historyEndpoint}?days=$days'),
            headers: _headers,
          )
          .timeout(ApiConfig.timeout);

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is List) {
          return decoded.map((e) => SensorReading.fromJson(e)).toList();
        } else if (decoded is Map && decoded.containsKey('readings')) {
          final List<dynamic> list = decoded['readings'] ?? [];
          return list.map((e) => SensorReading.fromJson(e)).toList();
        }
        throw ApiException('Invalid history format');
      }
      throw ApiException('Server error', response.statusCode);
    }, ApiConfig.maxRetries);
  }

  Future<Prediction> getPredictions() async {
    return _executeWithRetry(() async {
      final response = await _client
          .get(
            Uri.parse('${ApiConfig.baseUrl}${ApiConfig.predictionsEndpoint}'),
            headers: _headers,
          )
          .timeout(ApiConfig.timeout);

      if (response.statusCode == 200) {
        return Prediction.fromJson(jsonDecode(response.body));
      }
      throw ApiException('Server error', response.statusCode);
    }, ApiConfig.maxRetries);
  }

  Future<CommandResponse> sendPumpCommand(PumpCommand command) async {
    return _executeWithRetry(() async {
      final response = await _client
          .post(
            Uri.parse('${ApiConfig.baseUrl}${ApiConfig.commandEndpoint}'),
            headers: _headers,
            body: jsonEncode(command.toJson()),
          )
          .timeout(ApiConfig.timeout);

      if (response.statusCode == 200) {
        return CommandResponse.fromJson(jsonDecode(response.body));
      }
      throw ApiException('Server error', response.statusCode);
    }, ApiConfig.maxRetries);
  }

  Future<List<Alert>> getAlerts() async {
    return _executeWithRetry(() async {
      final response = await _client
          .get(
            Uri.parse('${ApiConfig.baseUrl}${ApiConfig.alertsEndpoint}'),
            headers: _headers,
          )
          .timeout(ApiConfig.timeout);

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is List) {
          return decoded.map((e) => Alert.fromJson(e)).toList();
        } else if (decoded is Map && decoded.containsKey('alerts')) {
          final List<dynamic> list = decoded['alerts'] ?? [];
          return list.map((e) => Alert.fromJson(e)).toList();
        }
        throw ApiException('Invalid alerts format');
      }
      throw ApiException('Server error', response.statusCode);
    }, ApiConfig.maxRetries);
  }

  Future<bool> markAlertRead(String id) async {
    return _executeWithRetry(() async {
      final response = await _client
          .post(
            Uri.parse('${ApiConfig.baseUrl}${ApiConfig.alertsEndpoint}/$id/read'),
            headers: _headers,
          )
          .timeout(ApiConfig.timeout);

      return response.statusCode == 200;
    }, ApiConfig.maxRetries);
  }

  Future<bool> registerFcmToken(String token) async {
    return _executeWithRetry(() async {
      final response = await _client
          .post(
            Uri.parse('${ApiConfig.baseUrl}${ApiConfig.fcmTokenEndpoint}'),
            headers: _headers,
            body: jsonEncode({'token': token}),
          )
          .timeout(ApiConfig.timeout);

      return response.statusCode == 200;
    }, 1);
  }

  void dispose() {
    _client.close();
  }
}
