import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aquaflow_mobile/models/backend_alert.dart';
import 'package:aquaflow_mobile/services/alert_processor.dart';
import 'package:aquaflow_mobile/services/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AlertProcessor & Backend Alert Tests', () {
    test('First run initializes baseline to max alert ID without notifying', () async {
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(AlertProcessor.lastNotifiedAlertIdKey), isFalse);

      final alerts = [
        const BackendAlert(
          id: 101,
          alertType: 'TDS_HIGH',
          message: 'TDS high',
          severity: 'warning',
          isRead: 0,
          resolved: 0,
          tds: 600.0,
          turbidity: 1.0,
          waterLevel: 50.0,
          temperature: 25.0,
          timestamp: '2026-10-07T10:00:00',
        ),
        const BackendAlert(
          id: 105,
          alertType: 'LEVEL_LOW',
          message: 'Level low',
          severity: 'critical',
          isRead: 0,
          resolved: 0,
          tds: 200.0,
          turbidity: 1.0,
          waterLevel: 10.0,
          temperature: 25.0,
          timestamp: '2026-10-07T10:05:00',
        ),
      ];

      final notifiedCount = await AlertProcessor.processAlerts(alerts);
      expect(notifiedCount, equals(0));
      expect(prefs.getInt(AlertProcessor.lastNotifiedAlertIdKey), equals(105));
    });

    test('Skips resolved alerts and junk ANOMALY sensor data', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(AlertProcessor.lastNotifiedAlertIdKey, 100);

      final alerts = [
        // Resolved alert
        const BackendAlert(
          id: 101,
          alertType: 'TDS_HIGH',
          message: 'TDS high',
          severity: 'warning',
          isRead: 0,
          resolved: 1, // RESOLVED
          tds: 600.0,
          turbidity: 1.0,
          waterLevel: 50.0,
          temperature: 25.0,
          timestamp: '2026-10-07T10:00:00',
        ),
        // Junk anomaly with all zero sensor values
        const BackendAlert(
          id: 102,
          alertType: 'ANOMALY',
          message: 'Anomaly detected',
          severity: 'warning',
          isRead: 0,
          resolved: 0,
          tds: 0.0,
          turbidity: 0.0,
          waterLevel: 0.0,
          temperature: 20.0,
          timestamp: '2026-10-07T10:01:00',
        ),
      ];

      final notifiedCount = await AlertProcessor.processAlerts(alerts);
      expect(notifiedCount, equals(0));
      // Baseline advances to avoid reprocessing
      expect(prefs.getInt(AlertProcessor.lastNotifiedAlertIdKey), equals(102));
    });
  });

  group('FCM Deduplication Tests', () {
    test('Deduplicates FCM by alert_id against stored baseline', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(AlertProcessor.lastNotifiedAlertIdKey, 200);

      // Same or lower alert_id should be suppressed
      final shouldNotifyOld = await NotificationService.shouldNotifyAndAdvanceFcm(
        data: {'alert_id': '200'},
        type: 'tds_high',
      );
      expect(shouldNotifyOld, isFalse);

      // Higher alert_id should be allowed and advance stored baseline
      final shouldNotifyNew = await NotificationService.shouldNotifyAndAdvanceFcm(
        data: {'alert_id': '201'},
        type: 'tds_high',
      );
      expect(shouldNotifyNew, isTrue);
      expect(prefs.getInt(AlertProcessor.lastNotifiedAlertIdKey), equals(201));
    });

    test('Falls back to 2-minute dedupe when no alert_id in FCM payload', () async {
      final first = await NotificationService.shouldNotifyAndAdvanceFcm(
        data: {},
        type: 'level_low',
      );
      expect(first, isTrue);

      final immediateSecond = await NotificationService.shouldNotifyAndAdvanceFcm(
        data: {},
        type: 'level_low',
      );
      expect(immediateSecond, isFalse);

      final differentType = await NotificationService.shouldNotifyAndAdvanceFcm(
        data: {},
        type: 'tds_high',
      );
      expect(differentType, isTrue);
    });
  });
}
