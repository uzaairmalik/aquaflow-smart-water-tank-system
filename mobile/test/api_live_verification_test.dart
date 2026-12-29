// ignore_for_file: avoid_print

import 'package:flutter_test/flutter_test.dart';
import 'package:aquaflow_mobile/services/api_service.dart';

void main() {
  test('Verify live backend API endpoints', () async {
    print('\n--- 1. Testing getCurrentReading() ---');
    try {
      final reading = await ApiService.getCurrentReading();
      print('SUCCESS: Latest reading fetched:');
      print('  ID: ${reading.id}');
      print('  Timestamp: ${reading.timestamp}');
      print('  Water Level: ${reading.waterLevelPercent}%');
      print('  TDS: ${reading.tdsPpm} ppm');
      print('  Turbidity: ${reading.turbidityNtu} NTU');
      print('  Temperature: ${reading.temperatureCelsius} °C');
      print('  Pump State: ${reading.pumpState}');
      print('  Quality Score: ${reading.qualityScore}');
    } catch (e) {
      print('ERROR in getCurrentReading: $e');
    }

    print('\n--- 2. Testing getHistoricalReadings(1) ---');
    try {
      final history = await ApiService.getHistoricalReadings(1);
      print('SUCCESS: Historical readings fetched count: ${history.length}');
      if (history.isNotEmpty) {
        final first = history.first;
        final last = history.last;
        print('  First reading: ${first.timestamp} | Level: ${first.waterLevelPercent}% | TDS: ${first.tdsPpm} ppm | Temp: ${first.temperatureCelsius} °C');
        print('  Last reading:  ${last.timestamp} | Level: ${last.waterLevelPercent}% | TDS: ${last.tdsPpm} ppm | Temp: ${last.temperatureCelsius} °C');
      }
    } catch (e) {
      print('ERROR in getHistoricalReadings: $e');
    }

    print('\n--- 3. Testing getLatestPrediction() ---');
    try {
      final pred = await ApiService.getLatestPrediction();
      print('SUCCESS: Prediction fetched:');
      print('  ID: ${pred.id}');
      print('  Hours until empty: ${pred.hoursUntilEmpty}');
      print('  Minutes until empty: ${pred.minutesUntilEmpty}');
      print('  Time formatted: ${pred.timeUntilEmptyFormatted}');
      print('  Recommended pump time: ${pred.pumpOnRecommendationTime}');
      print('  Usage rate: ${pred.usageRatePercentPerHour}%/hr');
      print('  Anomaly detected: ${pred.anomalyDetected}');
      print('  Model used: ${pred.modelUsed}');
      print('  Model MAE: ${pred.modelMae}');
    } catch (e) {
      print('ERROR in getLatestPrediction: $e');
    }

    print('\n--- 4. Testing getLatestCommandStatus() ---');
    try {
      final cmd = await ApiService.getLatestCommandStatus();
      print('SUCCESS: Latest command fetched:');
      print('  ID: ${cmd.commandId}');
      print('  Command: ${cmd.command}');
      print('  Relay ACK: ${cmd.relayConfirmed}');
      print('  Queued At: ${cmd.queuedAt}');
    } catch (e) {
      print('ERROR in getLatestCommandStatus: $e');
    }

    print('\n--- 5. Testing getRecentCommands() (relay confirmation list) ---');
    try {
      final cmds = await ApiService.getRecentCommands();
      print('SUCCESS: ${cmds.length} commands fetched (newest first)');
      for (final c in cmds.take(3)) {
        print('  #${c.commandId} ${c.command} status=${c.status.name} source=${c.source} at ${c.queuedAt}');
      }
    } catch (e) {
      print('ERROR in getRecentCommands: $e');
    }

    print('\n--- 6. Testing getAlerts() (notifications source) ---');
    try {
      final alerts = await ApiService.getAlerts();
      print('SUCCESS: ${alerts.length} alerts fetched');
      for (final a in alerts.take(3)) {
        print('  #${a.id} ${a.alertType} severity=${a.severity} resolved=${a.resolved}');
      }
    } catch (e) {
      print('ERROR in getAlerts: $e');
    }

    print('\n--- 7. Testing getHistoricalReadings(7) and (30) (History screen) ---');
    for (final days in [7, 30]) {
      try {
        final h = await ApiService.getHistoricalReadings(days);
        print('SUCCESS: $days days -> ${h.length} readings');
      } catch (e) {
        print('ERROR in getHistoricalReadings($days): $e');
      }
    }
  }, timeout: const Timeout(Duration(seconds: 180)));
}
