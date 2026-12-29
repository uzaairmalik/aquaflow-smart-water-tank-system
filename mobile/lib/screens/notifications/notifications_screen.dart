// lib/screens/notifications/notifications_screen.dart
// Notification Center: history of every alert/push the app has shown.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../config/theme_config.dart';
import '../../models/app_notification.dart';
import '../../providers/notification_center_provider.dart';
import '../../services/alert_processor.dart';
import '../../services/api_service.dart';
import '../../utils/formatters.dart';
import '../../widgets/aquaflow_background.dart';
import '../../widgets/aquaflow_header.dart';
import 'notification_detail_screen.dart';
import 'notification_style.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  bool _unreadOnly = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<NotificationCenterProvider>().load();
    });
  }

  /// Pull-to-refresh: run the same alert check the app does on resume
  /// (GET /api/alerts -> AlertProcessor), then reload the history.
  Future<void> _refresh() async {
    HapticFeedback.lightImpact();
    final center = context.read<NotificationCenterProvider>();
    try {
      final alerts = await ApiService.getAlerts();
      await AlertProcessor.processAlerts(alerts);
    } catch (e) {
      debugPrint('NotificationsScreen: alert check failed: $e');
    }
    await center.load();
  }

  void _showSnack(String message, {VoidCallback? onUndo}) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        action: onUndo == null
            ? null
            : SnackBarAction(label: 'Undo', onPressed: onUndo),
      ),
    );
  }

  Future<void> _confirmClearAll(NotificationCenterProvider center) async {
    final count = center.items.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AquaFlowColors.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: AquaFlowColors.borderSubtle),
        ),
        title: Text(
          'Clear all notifications?',
          style: GoogleFonts.bricolageGrotesque(
            color: AquaFlowColors.textPrimary,
            fontWeight: FontWeight.w600,
            fontSize: 20,
          ),
        ),
        content: Text(
          'This removes ${pluralize(count, 'notification')} from this device. '
          'Alerts on the server are not affected.',
          style: GoogleFonts.dmSans(color: AquaFlowColors.textSecondary, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: GoogleFonts.dmSans(color: AquaFlowColors.textMuted)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AquaFlowColors.dangerRed,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            child: Text('Clear all', style: GoogleFonts.dmSans(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    HapticFeedback.mediumImpact();
    final previous = await center.clearAll();
    if (!mounted) return;
    _showSnack(
      'Cleared ${pluralize(count, 'notification')}',
      onUndo: () => center.undoClearAll(previous),
    );
  }

  @override
  Widget build(BuildContext context) {
    final center = context.watch<NotificationCenterProvider>();
    final all = center.items;
    final visible = _unreadOnly ? center.unreadItems : all;

    return Scaffold(
      backgroundColor: AquaFlowColors.background,
      appBar: AquaFlowHeader(
        section: 'NOTIFICATIONS',
        showBack: true,
        actions: [
          IconButton(
            tooltip: 'Mark all as read',
            onPressed: center.unreadCount == 0
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    center.markAllRead();
                  },
            icon: Icon(
              Icons.done_all_rounded,
              color: center.unreadCount == 0
                  ? AquaFlowColors.outlineVariant
                  : AquaFlowColors.primary,
            ),
          ),
          IconButton(
            tooltip: 'Clear all',
            onPressed: all.isEmpty ? null : () => _confirmClearAll(center),
            icon: Icon(
              Icons.delete_sweep_outlined,
              color: all.isEmpty ? AquaFlowColors.outlineVariant : AquaFlowColors.textPrimary,
            ),
          ),
        ],
      ),
      body: AquaFlowBackground(
        child: !center.hasLoaded
            ? const Center(
                child: CircularProgressIndicator(color: AquaFlowColors.primaryContainer),
              )
            : RefreshIndicator(
                onRefresh: _refresh,
                color: AquaFlowColors.primaryContainer,
                backgroundColor: AquaFlowColors.surfaceCard,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(child: _buildTitleBar(center)),
                    if (visible.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _buildEmptyState(filtered: _unreadOnly && all.isNotEmpty),
                      )
                    else
                      ..._buildGroupedList(center, visible),
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildTitleBar(NotificationCenterProvider center) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Notifications',
            style: GoogleFonts.bricolageGrotesque(
              color: AquaFlowColors.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
            ),
          ),
          Text(
            center.unreadCount == 0
                ? 'You\'re all caught up'
                : '${pluralize(center.unreadCount, 'unread alert')} · tap one for details',
            style: GoogleFonts.dmSans(color: AquaFlowColors.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _filterChip('All', !_unreadOnly, () => setState(() => _unreadOnly = false)),
              const SizedBox(width: 8),
              _filterChip(
                center.unreadCount == 0 ? 'Unread' : 'Unread (${center.unreadCount})',
                _unreadOnly,
                () => setState(() => _unreadOnly = true),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: () {
          if (selected) return;
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? AquaFlowColors.primary : AquaFlowColors.surfaceCard,
            borderRadius: BorderRadius.circular(9999),
            border: Border.all(
              color: selected ? AquaFlowColors.primary : AquaFlowColors.borderSubtle,
            ),
          ),
          child: Text(
            label,
            style: GoogleFonts.dmSans(
              color: selected ? Colors.white : AquaFlowColors.textSecondary,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildGroupedList(
    NotificationCenterProvider center,
    List<AppNotification> items,
  ) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));

    String groupOf(AppNotification n) {
      final d = DateTime(n.receivedAt.year, n.receivedAt.month, n.receivedAt.day);
      if (!d.isBefore(today)) return 'Today';
      if (!d.isBefore(yesterday)) return 'Yesterday';
      return 'Earlier';
    }

    final groups = <String, List<AppNotification>>{};
    for (final n in items) {
      groups.putIfAbsent(groupOf(n), () => []).add(n);
    }

    final slivers = <Widget>[];
    for (final entry in groups.entries) {
      slivers.add(SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 6),
          child: Text(
            entry.key.toUpperCase(),
            style: GoogleFonts.dmSans(
              color: AquaFlowColors.textMuted,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
            ),
          ),
        ),
      ));
      slivers.add(SliverList.separated(
        itemCount: entry.value.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, i) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: _NotificationTile(
            notification: entry.value[i],
            isRead: center.isRead(entry.value[i]),
            onDeleted: (n) {
              center.delete(n.key);
              _showSnack('Notification deleted', onUndo: () => center.undoDelete(n.key));
            },
          ),
        ),
      ));
    }
    return slivers;
  }

  Widget _buildEmptyState({required bool filtered}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 24, 40, 80),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 84,
            height: 84,
            decoration: const BoxDecoration(
              color: AquaFlowColors.surfaceContainerLow,
              shape: BoxShape.circle,
            ),
            child: Icon(
              filtered ? Icons.mark_email_read_outlined : Icons.notifications_none_rounded,
              size: 40,
              color: AquaFlowColors.primaryContainer,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            filtered ? 'No unread notifications' : 'You\'re all caught up',
            textAlign: TextAlign.center,
            style: GoogleFonts.bricolageGrotesque(
              color: AquaFlowColors.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            filtered
                ? 'Everything here has been read.'
                : 'Alerts about water level, water quality and the pump will appear here. Pull down to check for new alerts.',
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(
              color: AquaFlowColors.textSecondary,
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  final AppNotification notification;
  final bool isRead;
  final ValueChanged<AppNotification> onDeleted;

  const _NotificationTile({
    required this.notification,
    required this.isRead,
    required this.onDeleted,
  });

  @override
  Widget build(BuildContext context) {
    final n = notification;
    final style = NotificationStyle.of(n);
    final age = DateTime.now().difference(n.receivedAt);
    final timeLabel = age.inHours < 24
        ? formatAge(age.isNegative ? Duration.zero : age)
        : DateFormat('d MMM, HH:mm').format(n.receivedAt);

    return Dismissible(
      key: ValueKey('notif-${n.key}'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) {
        HapticFeedback.mediumImpact();
        onDeleted(n);
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(
          color: AquaFlowColors.dangerRedTint,
          borderRadius: BorderRadius.circular(18),
        ),
        child: const Icon(Icons.delete_outline_rounded, color: AquaFlowColors.dangerRed),
      ),
      child: Semantics(
        button: true,
        label: '${isRead ? '' : 'Unread. '}${n.title}. ${n.body}. $timeLabel',
        excludeSemantics: true,
        child: Material(
          color: isRead ? AquaFlowColors.surfaceCard : const Color(0xFFF7FCFF),
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () {
              HapticFeedback.selectionClick();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => NotificationDetailScreen(notification: n),
                ),
              );
            },
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: isRead
                      ? AquaFlowColors.borderSubtle
                      : style.color.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: style.tint,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(style.icon, color: style.color, size: 21),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                n.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.dmSans(
                                  color: AquaFlowColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: isRead ? FontWeight.w600 : FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              timeLabel,
                              style: GoogleFonts.dmSans(
                                color: isRead ? AquaFlowColors.textMuted : style.color,
                                fontSize: 11,
                                fontWeight: isRead ? FontWeight.w500 : FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          n.body.isEmpty ? style.label : n.body,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            color: AquaFlowColors.textSecondary,
                            fontSize: 12.5,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!isRead) ...[
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(color: style.color, shape: BoxShape.circle),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
