// Tests for the Notification Center: persistence, de-duplication, retention,
// read/unread, delete/clear with undo, alert recording and tap payloads.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aquaflow_mobile/models/app_notification.dart';
import 'package:aquaflow_mobile/models/backend_alert.dart';
import 'package:aquaflow_mobile/providers/notification_center_provider.dart';
import 'package:aquaflow_mobile/services/alert_processor.dart';
import 'package:aquaflow_mobile/services/notification_service.dart';
import 'package:aquaflow_mobile/services/notification_store.dart';

AppNotification _n(String key, DateTime at, {String type = 'TDS_HIGH'}) => AppNotification(
      key: key,
      title: 'Title $key',
      body: 'Body $key',
      type: type,
      receivedAt: at,
      source: NotificationSource.alert,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('NotificationStore', () {
    test('records, de-duplicates by key and returns newest first', () async {
      final t = DateTime.now();
      expect(await NotificationStore.record(_n('alert:1', t.subtract(const Duration(minutes: 5)))), isTrue);
      expect(await NotificationStore.record(_n('alert:2', t)), isTrue);
      expect(await NotificationStore.record(_n('alert:1', t)), isFalse); // duplicate

      final items = await NotificationStore.loadVisible();
      expect(items.map((e) => e.key), ['alert:2', 'alert:1']);
    });

    test('prunes entries older than 30 days and caps the size', () async {
      final now = DateTime.now();
      await NotificationStore.record(_n('old', now.subtract(const Duration(days: 40))), now: now);
      for (var i = 0; i < NotificationStore.maxEntries + 5; i++) {
        await NotificationStore.record(_n('k$i', now.subtract(Duration(seconds: i))), now: now);
      }
      final items = await NotificationStore.loadVisible();
      expect(items.length, NotificationStore.maxEntries);
      expect(items.any((e) => e.key == 'old'), isFalse);
      expect(items.first.key, 'k0');
    });

    test('malformed stored entries are skipped, not fatal', () async {
      SharedPreferences.setMockInitialValues({
        NotificationStore.historyKey:
            '[{"key":"ok","title":"t","body":"b","type":"x","receivedAt":"${DateTime.now().toIso8601String()}","source":"push"},{"bad":1},42]',
      });
      final items = await NotificationStore.loadVisible();
      expect(items.single.key, 'ok');
      expect(items.single.source, NotificationSource.push);
    });
  });

  group('NotificationCenterProvider', () {
    Future<NotificationCenterProvider> seeded() async {
      final t = DateTime.now();
      await NotificationStore.record(_n('a', t.subtract(const Duration(minutes: 2))));
      await NotificationStore.record(_n('b', t.subtract(const Duration(minutes: 1))));
      await NotificationStore.record(_n('c', t));
      final p = NotificationCenterProvider(observeLifecycle: false);
      await p.load();
      return p;
    }

    test('unread count, mark read / unread / all read persist', () async {
      final p = await seeded();
      expect(p.unreadCount, 3);

      await p.markRead('b');
      expect(p.unreadCount, 2);
      expect(p.isRead(p.findByKey('b')!), isTrue);

      final reloaded = NotificationCenterProvider(observeLifecycle: false);
      await reloaded.load();
      expect(reloaded.unreadCount, 2);

      await p.markUnread('b');
      expect(p.unreadCount, 3);

      await p.markAllRead();
      expect(p.unreadCount, 0);
      p.dispose();
      reloaded.dispose();
    });

    test('delete and undo', () async {
      final p = await seeded();
      await p.delete('b');
      expect(p.items.map((e) => e.key), ['c', 'a']);
      await p.undoDelete('b');
      expect(p.items.map((e) => e.key), ['c', 'b', 'a']);
      p.dispose();
    });

    test('clear all hides existing items, keeps new ones, and can be undone', () async {
      final p = await seeded();
      final previous = await p.clearAll(now: DateTime.now().add(const Duration(seconds: 1)));
      expect(p.items, isEmpty);

      await NotificationStore.record(_n('new', DateTime.now().add(const Duration(seconds: 5))));
      await p.load();
      expect(p.items.map((e) => e.key), ['new']);

      await p.undoClearAll(previous);
      expect(p.items.length, 4);
      p.dispose();
    });

    test('reloads automatically when the store changes', () async {
      final p = NotificationCenterProvider(observeLifecycle: false);
      await p.load();
      expect(p.items, isEmpty);
      await NotificationStore.record(_n('live', DateTime.now()));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(p.items.single.key, 'live');
      p.dispose();
    });
  });

  test('AlertProcessor records shown alerts with their sensor snapshot', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(AlertProcessor.lastNotifiedAlertIdKey, 100);

    await AlertProcessor.processAlerts(const [
      BackendAlert(
        id: 101,
        alertType: 'TDS_HIGH',
        message: 'TDS high',
        severity: 'critical',
        isRead: 0,
        resolved: 0,
        tds: 640.0,
        turbidity: 1.2,
        waterLevel: 55.0,
        temperature: 24.0,
        timestamp: '2026-12-15T10:00:00',
      ),
    ]);

    final items = await NotificationStore.loadVisible();
    final n = items.single;
    expect(n.key, 'alert:101');
    expect(n.alertId, 101);
    expect(n.severity, 'critical');
    expect(n.isCritical, isTrue);
    expect(n.category, NotificationCategory.quality);
    expect(n.readings['tds'], 640.0);
    expect(n.eventTimestamp, '2026-12-15T10:00:00');
    expect(n.systemNotificationId, 101);
  });

  group('Notification tap routing', () {
    test('parses JSON payloads and legacy plain-type payloads', () {
      final json = NotificationService.parsePayload('{"type":"TDS_HIGH","key":"alert:7"}');
      expect(json.type, 'TDS_HIGH');
      expect(json.key, 'alert:7');

      final legacy = NotificationService.parsePayload('DRY_RUN');
      expect(legacy.type, 'DRY_RUN');
      expect(legacy.key, isNull);
    });

    test('types route to the same tabs as before', () {
      expect(NotificationService.tabIndexForType('TDS_HIGH'), 1);
      expect(NotificationService.tabIndexForType('quality_critical'), 1);
      expect(NotificationService.tabIndexForType('DRY_RUN'), 4);
      expect(NotificationService.tabIndexForType('pump_on'), 4);
      expect(NotificationService.tabIndexForType('LEVEL_LOW'), 0);
      expect(NotificationService.tabIndexForType(null), 0);
    });
  });
}
