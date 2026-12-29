// lib/services/notification_service.dart
// Handles all Firebase Cloud Messaging (FCM) setup and event handling.
// Called once at app startup from main.dart.
// Manages: permission requests, token retrieval, token registration,
//          foreground notifications, background notification taps,
//          and deduplication with backend alert IDs.

import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';
import 'package:flutter/material.dart';
import '../app.dart';               // For navigatorKey and notificationTabIndex
import '../config/theme_config.dart';  // For AquaFlowColors.primaryTeal
import '../models/app_notification.dart';
import 'notification_store.dart';
import 'firebase_bootstrap.dart';

// Background message handler — MUST be a top-level function (not in a class)
// Called when a notification arrives and the app is fully in the background.
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await FirebaseBootstrap.ensureInitialized();
    debugPrint('Background notification received: ${message.notification?.title}');
    debugPrint('Background notification body: ${message.notification?.body}');
    debugPrint('Background notification data: ${message.data}');

    final title = message.notification?.title ??
        (message.data['title'] as String?) ??
        'AquaFlow Alert';
    final body = message.notification?.body ??
        (message.data['body'] as String?) ??
        (message.data['message'] as String?) ??
        '';
    final type = (message.data['type'] as String?) ?? 'water_alert';

    final shouldNotify = await NotificationService.shouldNotifyAndAdvanceFcm(
      data: message.data,
      type: type,
    );

    if (!shouldNotify) {
      debugPrint('AquaFlow BG FCM: Suppressed duplicate FCM message');
      return;
    }

    final dynamic rawAlertId = message.data['alert_id'] ?? message.data['id'];
    final int? alertId = rawAlertId != null ? int.tryParse(rawAlertId.toString()) : null;

    await NotificationService.showSystemNotification(
      title: title,
      body: body,
      type: type,
      notificationId: alertId,
      recordKey: NotificationService.keyForRemoteMessage(message),
      source: NotificationSource.push,
      alertId: alertId,
    );
  } catch (e) {
    debugPrint('Error handling background messaging: $e');
  }
}

class NotificationService {
  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static const AndroidNotificationChannel _criticalChannel = AndroidNotificationChannel(
    'aquaflow_critical_alerts',
    'AquaFlow Alerts',
    description: 'Critical water monitoring and threshold alert notifications',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
  );

  static const AndroidNotificationChannel _monitoringChannel = AndroidNotificationChannel(
    'aquaflow_monitoring',
    'AquaFlow Monitoring',
    description: 'Ongoing background water tank monitoring service',
    importance: Importance.low,
    playSound: false,
    enableVibration: false,
    showBadge: false,
  );

  static bool _localNotificationsInitialized = false;

  // Initialize native local notifications and channels.
  // [handleLaunchTap] is true only for the main UI isolate: if the app was
  // started by tapping one of our notifications, route to it.
  static Future<void> initializeLocalNotifications({bool handleLaunchTap = false}) async {
    if (_localNotificationsInitialized) {
      if (handleLaunchTap) await _handleLaunchNotification();
      return;
    }
    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const InitializationSettings initializationSettings =
        InitializationSettings(android: initializationSettingsAndroid);

    try {
      await _localNotifications.initialize(
        settings: initializationSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          _handleTapPayload(response.payload);
        },
      );

      final androidImplementation = _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      if (androidImplementation != null) {
        await androidImplementation.createNotificationChannel(_criticalChannel);
        await androidImplementation.createNotificationChannel(_monitoringChannel);
        await androidImplementation.requestNotificationsPermission();
      }
      _localNotificationsInitialized = true;
      debugPrint('AquaFlow: Local notifications initialized successfully');
      if (handleLaunchTap) await _handleLaunchNotification();
    } catch (e) {
      debugPrint('AquaFlow: Local notifications initialization warning: $e');
    }
  }

  // Explicitly prompt user for notification permission from active UI
  static Future<void> requestNotificationPermission() async {
    try {
      final androidImplementation = _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      if (androidImplementation != null) {
        await androidImplementation.requestNotificationsPermission();
      }
      // Firebase now initialises after the first frame; wait for it.
      await FirebaseBootstrap.ensureInitialized();
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
    } catch (e) {
      debugPrint('AquaFlow: Permission request warning: $e');
    }
  }

  // Call this ONCE from main.dart.
  // Initializes Firebase, local notifications, requests permission, retrieves FCM token,
  // registers with the Flask backend, and sets up message listeners.
  static Future<void> initialize() async {
    try {
      // Step 1: Ensure local notifications and channels are ready
      await initializeLocalNotifications();

      // Step 2: Initialize Firebase
      await FirebaseBootstrap.ensureInitialized();

      // Check if running with dummy placeholder or unconfigured google-services.json
      final options = Firebase.app().options;
      final apiKey = options.apiKey;
      debugPrint('AquaFlow: Initialized Firebase with API Key: "$apiKey"');

      if (apiKey.isEmpty || 
          !apiKey.startsWith('AIzaSy') || 
          apiKey.toLowerCase().contains('dummy')) {
        debugPrint('AquaFlow: Placeholder or empty API Key detected. Skipping FCM token registration.');
        return;
      }

      // Step 3: Register the background message handler
      FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

      FirebaseMessaging messaging = FirebaseMessaging.instance;

      // Step 4: Request notification permission from user (Android 13+)
      try {
        await messaging.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
      } catch (e) {
        debugPrint('AquaFlow: Notification permission request warning: $e');
      }

      // Step 5: Always retrieve and register FCM token with Flask backend
      try {
        String? token = await messaging.getToken();
        if (token != null) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('fcm_token', token);
          await ApiService.registerFcmToken(token);
          debugPrint('AquaFlow: FCM Token registered successfully: ${token.substring(0, 20)}...');
        }
      } catch (e) {
        debugPrint('AquaFlow: Failed to get FCM token: $e');
      }

      // Step 6: Listen for token refreshes
      messaging.onTokenRefresh.listen((newToken) async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('fcm_token', newToken);
        await ApiService.registerFcmToken(newToken);
        debugPrint('AquaFlow: FCM Token refreshed and re-registered');
      });

      // Step 7: Handle foreground notifications
      FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
        debugPrint('Foreground notification title: ${message.notification?.title}');
        debugPrint('Foreground notification body: ${message.notification?.body}');
        debugPrint('Foreground notification data: ${message.data}');

        final title = message.notification?.title ??
            (message.data['title'] as String?) ??
            'AquaFlow Alert';
        final body = message.notification?.body ??
            (message.data['body'] as String?) ??
            (message.data['message'] as String?) ??
            '';
        final type = (message.data['type'] as String?) ?? 'water_alert';

        final shouldNotify = await shouldNotifyAndAdvanceFcm(
          data: message.data,
          type: type,
        );

        if (!shouldNotify) {
          debugPrint('AquaFlow FG FCM: Suppressed duplicate FCM message');
          return;
        }

        final dynamic rawAlertId = message.data['alert_id'] ?? message.data['id'];
        final int? alertId = rawAlertId != null ? int.tryParse(rawAlertId.toString()) : null;
        final key = keyForRemoteMessage(message);

        // 1. Post Android system notification so heads-up banner appears
        await showSystemNotification(
          title: title,
          body: body,
          type: type,
          notificationId: alertId,
          recordKey: key,
          source: NotificationSource.push,
          alertId: alertId,
        );

        // 2. Also show in-app SnackBar reliably
        showInAppAlertBanner(
          title: title,
          body: body,
          type: type,
          notificationKey: key,
        );
      });

      // Step 8: Handle notification tap when app is in BACKGROUND (not terminated)
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        debugPrint('Notification tapped from background: ${message.data}');
        final type = message.data['type'] as String?;
        openNotification(type: type, key: keyForRemoteMessage(message));
      });

      // Step 9: Handle tap when app was COMPLETELY killed and user taps notification
      final RemoteMessage? initialMessage =
          await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null) {
        Future.delayed(const Duration(milliseconds: 500), () {
          final type = initialMessage.data['type'] as String?;
          openNotification(type: type, key: keyForRemoteMessage(initialMessage));
        });
      }
    } catch (e) {
      debugPrint('Firebase/FCM initialization failed: $e');
    }
  }

  /// Evaluates incoming FCM payload against persisted last_notified_alert_id.
  /// Deduplicates:
  /// - If alert_id present and <= last_notified_alert_id: returns false.
  /// - If alert_id present and > last_notified_alert_id: advances last_notified_alert_id and returns true.
  /// - If no alert_id: falls back to 2-minute type deduplication window.
  static Future<bool> shouldNotifyAndAdvanceFcm({
    required Map<String, dynamic> data,
    required String type,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();

      final dynamic rawAlertId = data['alert_id'] ?? data['id'];
      int? alertId;
      if (rawAlertId != null) {
        alertId = int.tryParse(rawAlertId.toString());
      }

      final int lastNotifiedId = prefs.getInt('last_notified_alert_id') ?? 0;

      if (alertId != null) {
        if (alertId <= lastNotifiedId) {
          debugPrint('AquaFlow FCM Dedupe: Alert ID $alertId <= $lastNotifiedId — suppressed');
          return false;
        }
        // Advance baseline to this alertId
        await prefs.setInt('last_notified_alert_id', alertId);
        debugPrint('AquaFlow FCM Dedupe: Advanced baseline to alert ID $alertId');
        return true;
      } else {
        // Fallback dedupe by type within 2-minute window
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final lastType = prefs.getString('last_fcm_notif_type');
        final lastTime = prefs.getInt('last_fcm_notif_time') ?? 0;

        if (lastType == type && (nowMs - lastTime) < 120000) {
          debugPrint('AquaFlow FCM Dedupe: Type "$type" within 2m window — suppressed');
          return false;
        }

        await prefs.setString('last_fcm_notif_type', type);
        await prefs.setInt('last_fcm_notif_time', nowMs);
        return true;
      }
    } catch (e) {
      debugPrint('AquaFlow FCM Dedupe check error: $e');
      return true; // fail open
    }
  }

  /// Stable history key for an FCM message: alert-backed pushes share the key
  /// of the polled alert (`alert:<id>`) so the same alert is listed once.
  static String keyForRemoteMessage(RemoteMessage message) {
    final rawAlertId = message.data['alert_id'];
    final alertId = rawAlertId != null ? int.tryParse(rawAlertId.toString()) : null;
    if (alertId != null) return 'alert:$alertId';
    final id = message.messageId ??
        message.data['id']?.toString() ??
        DateTime.now().millisecondsSinceEpoch.toString();
    return 'push:$id';
  }

  /// Opens a notification the user tapped (tray, in-app banner or FCM):
  /// switches to the relevant tab and, when the notification is in the
  /// history, opens its detail page on top of that tab.
  static void openNotification({String? type, String? key}) {
    if (key != null && key.isNotEmpty) {
      pendingNotificationKey.value = key;
    }
    _navigateToTab(tabIndexForType(type));
  }

  static void _handleTapPayload(String? payload) {
    if (payload == null || payload.isEmpty) return;
    final parsed = parsePayload(payload);
    openNotification(type: parsed.type, key: parsed.key);
  }

  /// Payloads are JSON `{type, key}`. Notifications posted by older builds
  /// carried just the type string; those still route to the right tab.
  static ({String? type, String? key}) parsePayload(String payload) {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        return (type: decoded['type']?.toString(), key: decoded['key']?.toString());
      }
    } catch (_) {
      // Legacy plain-type payload
    }
    return (type: payload, key: null);
  }

  static bool _launchTapHandled = false;

  /// Tapping a notification while the app is fully closed launches the app,
  /// but onDidReceiveNotificationResponse is NOT called for that tap, so the
  /// launch details must be read explicitly (previously this tap was lost).
  static Future<void> _handleLaunchNotification() async {
    if (_launchTapHandled) return;
    _launchTapHandled = true;
    try {
      final details = await _localNotifications.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp == true) {
        _handleTapPayload(details!.notificationResponse?.payload);
      }
    } catch (e) {
      debugPrint('AquaFlow: launch notification check failed: $e');
    }
  }

  /// Removes a notification from the system tray (e.g. once read in-app).
  static Future<void> cancelSystemNotification(int id) async {
    try {
      await _localNotifications.cancel(id: id);
    } catch (e) {
      debugPrint('AquaFlow: cancel notification $id failed: $e');
    }
  }

  // Maps notification type string → bottom nav tab index
  // Used for tap-to-navigate routing
  static int tabIndexForType(String? type) => _getTabIndexForType(type);

  static int _getTabIndexForType(String? type) {
    if (type == null) return 0;
    final t = type.toLowerCase();
    if (t.contains('tds') || t.contains('turbidity') || t.contains('quality')) {
      return 1;  // Water Quality tab
    }
    if (t.contains('pump') || t.contains('dry_run') || t.contains('control')) {
      return 4;  // Remote Control tab
    }
    return 0;    // Dashboard tab (Level, Overflow, Anomaly, etc.)
  }

  // Navigate to the specified tab index
  static void _navigateToTab(int tabIndex) {
    notificationTabIndex.value = tabIndex;
  }

  // Posts a high-priority system notification to Android notification drawer / lockscreen
  // Every notification shown is also recorded in the in-app Notification
  // Center history (works from background isolates too).
  static Future<void> showSystemNotification({
    required String title,
    required String body,
    String? type,
    int? notificationId,
    String? recordKey,
    NotificationSource source = NotificationSource.app,
    int? alertId,
    String? severity,
    String? eventTimestamp,
    Map<String, double>? readings,
  }) async {
    final int id = notificationId ?? DateTime.now().millisecondsSinceEpoch.remainder(100000);
    final key = recordKey ?? 'local:${DateTime.now().microsecondsSinceEpoch}';
    await NotificationStore.record(AppNotification(
      key: key,
      title: title,
      body: body,
      type: type ?? 'general',
      receivedAt: DateTime.now(),
      source: source,
      alertId: alertId,
      severity: severity,
      eventTimestamp: eventTimestamp,
      readings: readings ?? const {},
      systemNotificationId: id,
    ));

    try {
      if (!_localNotificationsInitialized) {
        await initializeLocalNotifications();
      }
      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'aquaflow_critical_alerts',
        'AquaFlow Alerts',
        channelDescription: 'Critical water monitoring and threshold alert notifications',
        importance: Importance.max,
        priority: Priority.high,
        showWhen: true,
        enableVibration: true,
        playSound: true,
        onlyAlertOnce: false,
        channelShowBadge: true,
      );
      const NotificationDetails platformDetails = NotificationDetails(
        android: androidDetails,
      );
      await _localNotifications.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: platformDetails,
        payload: jsonEncode({'type': type, 'key': key}),
      );
      debugPrint('AquaFlow: System notification posted successfully (id=$id): "$title" - "$body"');
    } catch (e, stack) {
      debugPrint('AquaFlow: Failed to post system notification: $e\n$stack');
    }
  }

  // Shows an in-app SnackBar banner in foreground
  static void showInAppAlertBanner({
    required String title,
    required String body,
    String? type,
    String? notificationKey,
  }) {
    final messenger = scaffoldMessengerKey.currentState ??
        (navigatorKey.currentContext != null && navigatorKey.currentContext!.mounted
            ? ScaffoldMessenger.of(navigatorKey.currentContext!)
            : null);
    if (messenger != null) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
              ),
              if (body.isNotEmpty)
                Text(
                  body,
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
            ],
          ),
          backgroundColor: AquaFlowColors.warningOrange,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: 'View',
            textColor: Colors.white,
            onPressed: () {
              openNotification(type: type, key: notificationKey);
            },
          ),
        ),
      );
    }
  }

  // Returns the stored FCM token (for debugging/display in Settings screen)
  static Future<String?> getStoredToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('fcm_token');
  }
}
