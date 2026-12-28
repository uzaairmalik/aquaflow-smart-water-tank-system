import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import '../models/alert.dart';

typedef NotificationCallback = void Function(RemoteMessage);

class FcmService {
  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  NotificationCallback? onNotification;
  String? _token;

  String? get token => _token;

  Future<void> initialize({NotificationCallback? onNotification}) async {
    this.onNotification = onNotification;

    NotificationSettings settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    if (settings.authorizationStatus == AuthorizationStatus.authorized) {
      _token = await _messaging.getToken();
      _messaging.onTokenRefresh.listen((token) => _token = token);
      _setupMessageHandler();
    }
  }

  void _setupMessageHandler() {
    FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
    FirebaseMessaging.onMessageOpenedApp.listen(_handleMessageOpenedApp);
    FirebaseMessaging.onBackgroundMessage(_handleBackgroundMessage);
  }

  void _handleForegroundMessage(RemoteMessage message) {
    if (onNotification != null) {
      onNotification!(message);
    }
  }

  void _handleMessageOpenedApp(RemoteMessage message) {
    if (onNotification != null) {
      onNotification!(message);
    }
  }

  @pragma('vm:entry-point')
  static Future<void> _handleBackgroundMessage(RemoteMessage message) async {
    // Handle background notifications
  }

  Future<Alert?> parseNotification(RemoteMessage message) async {
    final data = message.data;
    final type = data['type'] ?? 'low_water';

    return Alert(
      id: message.messageId ?? '',
      type: _parseAlertType(type),
      title: message.notification?.title ?? '',
      body: message.notification?.body ?? '',
      priority: data['priority'] == 'critical' ? AlertPriority.critical : AlertPriority.high,
      timestamp: DateTime.now(),
    );
  }

  AlertType _parseAlertType(String type) {
    switch (type) {
      case 'low_water':
        return AlertType.lowWater;
      case 'tank_full':
        return AlertType.tankFull;
      case 'tds_warning':
        return AlertType.tdsWarning;
      case 'turbidity_alert':
        return AlertType.turbidityAlert;
      case 'anomaly':
        return AlertType.anomalyDetected;
      case 'motor_protection':
        return AlertType.motorProtection;
      default:
        return AlertType.lowWater;
    }
  }

  Future<void> deleteToken() async {
    await _messaging.deleteToken();
    _token = null;
  }
}