// lib/screens/notifications/notification_style.dart
// Shared visual mapping for notification categories (icon, colours, labels).

import 'package:flutter/material.dart';
import '../../config/theme_config.dart';
import '../../models/app_notification.dart';

class NotificationStyle {
  final IconData icon;
  final Color color;
  final Color tint;
  final String label;

  const NotificationStyle(this.icon, this.color, this.tint, this.label);

  static NotificationStyle of(AppNotification n) {
    final critical = n.isCritical;
    switch (n.category) {
      case NotificationCategory.quality:
        return NotificationStyle(
          Icons.science_outlined,
          critical ? AquaFlowColors.dangerRed : AquaFlowColors.warningOrange,
          critical ? AquaFlowColors.dangerRedTint : AquaFlowColors.warningOrangeTint,
          'Water quality',
        );
      case NotificationCategory.level:
        return NotificationStyle(
          Icons.water_drop_outlined,
          critical ? AquaFlowColors.dangerRed : AquaFlowColors.primaryContainer,
          critical ? AquaFlowColors.dangerRedTint : AquaFlowColors.primaryFixed,
          'Water level',
        );
      case NotificationCategory.pump:
        return NotificationStyle(
          Icons.power_settings_new_rounded,
          critical ? AquaFlowColors.dangerRed : AquaFlowColors.secondary,
          critical ? AquaFlowColors.dangerRedTint : AquaFlowColors.safeGreenTint,
          'Pump',
        );
      case NotificationCategory.anomaly:
        return const NotificationStyle(
          Icons.insights_rounded,
          AquaFlowColors.warningOrange,
          AquaFlowColors.warningOrangeTint,
          'Anomaly',
        );
      case NotificationCategory.general:
        return const NotificationStyle(
          Icons.notifications_none_rounded,
          AquaFlowColors.primary,
          AquaFlowColors.surfaceContainerLow,
          'Alert',
        );
    }
  }

  /// Name of the bottom-nav tab a notification routes to.
  static String tabName(int index) {
    switch (index) {
      case 1:
        return 'Water Quality';
      case 2:
        return 'Predictions';
      case 3:
        return 'History';
      case 4:
        return 'Remote Control';
      default:
        return 'Home';
    }
  }
}
