// lib/screens/notifications/notification_detail_screen.dart
// Full view of one notification: message, time, sensor snapshot, source,
// and a shortcut to the screen it relates to.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../app.dart' show notificationTabIndex;
import '../../config/app_constants.dart';
import '../../config/theme_config.dart';
import '../../models/app_notification.dart';
import '../../providers/notification_center_provider.dart';
import '../../services/notification_service.dart';
import '../../utils/formatters.dart';
import '../../widgets/aquaflow_background.dart';
import '../../widgets/aquaflow_header.dart';
import 'notification_style.dart';
import '../../utils/server_time.dart';

class NotificationDetailScreen extends StatefulWidget {
  final AppNotification notification;

  const NotificationDetailScreen({super.key, required this.notification});

  @override
  State<NotificationDetailScreen> createState() => _NotificationDetailScreenState();
}

class _NotificationDetailScreenState extends State<NotificationDetailScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Opening a notification marks it read and removes it from the tray.
      context.read<NotificationCenterProvider>().markRead(widget.notification.key);
      final trayId = widget.notification.systemNotificationId;
      if (trayId != null) NotificationService.cancelSystemNotification(trayId);
    });
  }

  void _openRelatedScreen() {
    HapticFeedback.selectionClick();
    final tab = NotificationService.tabIndexForType(widget.notification.type);
    Navigator.of(context).popUntil((route) => route.isFirst);
    notificationTabIndex.value = tab;
  }

  Future<void> _delete() async {
    final center = context.read<NotificationCenterProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final key = widget.notification.key;
    HapticFeedback.mediumImpact();
    await center.delete(key);
    if (!mounted) return;
    Navigator.of(context).pop();
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Notification deleted'),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(label: 'Undo', onPressed: () => center.undoDelete(key)),
      ),
    );
  }

  Future<void> _markUnread() async {
    HapticFeedback.selectionClick();
    await context.read<NotificationCenterProvider>().markUnread(widget.notification.key);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.notification;
    final style = NotificationStyle.of(n);
    final tab = NotificationService.tabIndexForType(n.type);
    final age = DateTime.now().difference(n.receivedAt);
    final eventTime = parseServerTime(n.eventTimestamp);

    return Scaffold(
      backgroundColor: AquaFlowColors.background,
      appBar: AquaFlowHeader(
        section: 'NOTIFICATION',
        showBack: true,
        actions: [
          IconButton(
            tooltip: 'Mark as unread',
            onPressed: _markUnread,
            icon: const Icon(Icons.mark_email_unread_outlined, color: AquaFlowColors.textPrimary),
          ),
          IconButton(
            tooltip: 'Delete',
            onPressed: _delete,
            icon: const Icon(Icons.delete_outline_rounded, color: AquaFlowColors.textPrimary),
          ),
        ],
      ),
      body: AquaFlowBackground(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          children: [
            // Hero card
            Container(
              padding: const EdgeInsets.all(22),
              decoration: _cardDecoration(border: style.color.withValues(alpha: 0.35)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: style.tint,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(style.icon, color: style.color, size: 26),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _chip(style.label.toUpperCase(), style.color, style.tint),
                            if (n.severity != null && n.severity!.isNotEmpty)
                              _chip(
                                n.severity!.toUpperCase(),
                                n.isCritical ? AquaFlowColors.dangerRed : AquaFlowColors.textSecondary,
                                n.isCritical ? AquaFlowColors.dangerRedTint : AquaFlowColors.surfaceContainerLow,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    n.title,
                    style: GoogleFonts.bricolageGrotesque(
                      color: AquaFlowColors.textPrimary,
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${DateFormat('EEE, d MMM yyyy · HH:mm').format(n.receivedAt)}  ·  ${formatAgeLong(age.isNegative ? Duration.zero : age)}',
                    style: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 12),
                  ),
                  if (n.body.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    SelectableText(
                      n.body,
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontSize: 15,
                        height: 1.45,
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // Sensor snapshot captured with the alert
            if (n.readings.isNotEmpty) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: _cardDecoration(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _sectionLabel('READINGS AT THE TIME OF THE ALERT'),
                    const SizedBox(height: 12),
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      // Nested grids otherwise inherit the safe-area padding.
                      padding: EdgeInsets.zero,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 2.3,
                      children: [
                        if (n.readings['waterLevel'] != null)
                          _reading('Water level', '${n.readings['waterLevel']!.toStringAsFixed(0)}%',
                              AquaFlowConstants.getLevelColor(n.readings['waterLevel']!)),
                        if (n.readings['tds'] != null)
                          _reading('TDS', '${n.readings['tds']!.toStringAsFixed(0)} ppm',
                              AquaFlowConstants.getTdsColor(n.readings['tds']!)),
                        if (n.readings['turbidity'] != null)
                          _reading('Turbidity', '${n.readings['turbidity']!.toStringAsFixed(1)} NTU',
                              AquaFlowConstants.getTurbidityColor(n.readings['turbidity']!)),
                        if (n.readings['temperature'] != null)
                          _reading('Temperature', '${n.readings['temperature']!.toStringAsFixed(1)} °C',
                              AquaFlowConstants.getTemperatureColor(n.readings['temperature']!)),
                      ],
                    ),
                  ],
                ),
              ),
            ],

            // Details
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: _cardDecoration(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionLabel('DETAILS'),
                  const SizedBox(height: 10),
                  _detailRow('Source', switch (n.source) {
                    NotificationSource.alert => 'Backend alert monitor',
                    NotificationSource.push => 'Push notification',
                    NotificationSource.app => 'AquaFlow app',
                  }),
                  if (n.alertId != null) _detailRow('Alert ID', '#${n.alertId}'),
                  _detailRow('Type', n.type.replaceAll('_', ' ').toUpperCase()),
                  if (eventTime != null)
                    _detailRow('Recorded by server', DateFormat('d MMM yyyy, HH:mm:ss').format(eventTime)),
                  _detailRow('Received on phone', DateFormat('d MMM yyyy, HH:mm:ss').format(n.receivedAt)),
                ],
              ),
            ),

            const SizedBox(height: 20),
            SizedBox(
              height: 52,
              child: ElevatedButton.icon(
                onPressed: _openRelatedScreen,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AquaFlowColors.primary,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 20),
                label: Text(
                  'Open ${NotificationStyle.tabName(tab)}',
                  style: GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  BoxDecoration _cardDecoration({Color? border}) => BoxDecoration(
        color: AquaFlowColors.surfaceCard,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: border ?? AquaFlowColors.borderSubtle, width: 1),
        boxShadow: const [
          BoxShadow(color: Color(0x060F1D23), blurRadius: 8, offset: Offset(0, 2)),
        ],
      );

  Widget _chip(String text, Color fg, Color bg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(9999)),
        child: Text(
          text,
          style: GoogleFonts.dmSans(color: fg, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.4),
        ),
      );

  Widget _sectionLabel(String text) => Text(
        text,
        style: GoogleFonts.dmSans(
          color: AquaFlowColors.textSecondary,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      );

  Widget _reading(String label, String value, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AquaFlowColors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(label, style: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 11)),
            const SizedBox(height: 2),
            Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    value,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.bricolageGrotesque(
                      color: AquaFlowColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _detailRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 140,
              child: Text(label, style: GoogleFonts.dmSans(color: AquaFlowColors.textSecondary, fontSize: 13)),
            ),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: GoogleFonts.dmSans(
                  color: AquaFlowColors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
}
