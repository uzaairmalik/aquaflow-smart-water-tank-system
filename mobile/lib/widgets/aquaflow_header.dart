// lib/widgets/aquaflow_header.dart
// Shared top bar for every main screen (Stitch UI 2.0 Warm Porcelain).
// Replaces six hand-copied headers so the brand block, section label and
// profile avatar look and behave identically everywhere.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../config/theme_config.dart';
import '../providers/auth_provider.dart';
import '../providers/notification_center_provider.dart';
import '../utils/formatters.dart';
import '../utils/provider_utils.dart';

class AquaFlowHeader extends StatelessWidget implements PreferredSizeWidget {
  /// Upper-case section label shown under the brand name (e.g. "HOME").
  final String section;

  /// Shows a back arrow instead of the profile avatar (used by pushed routes).
  final bool showBack;

  /// Extra trailing buttons (used by pushed routes such as Notifications).
  final List<Widget> actions;

  const AquaFlowHeader({
    super.key,
    required this.section,
    this.showBack = false,
    this.actions = const [],
  });

  @override
  Size get preferredSize => const Size.fromHeight(60);

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AquaFlowColors.background.withValues(alpha: 0.95),
        border: const Border(
          bottom: BorderSide(color: AquaFlowColors.borderSubtle, width: 1.0),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.only(
            left: showBack ? 8 : 20,
            right: 14,
            top: 6,
            bottom: 6,
          ),
          child: Row(
            children: [
              if (showBack) ...[
                IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back,
                      color: AquaFlowColors.textPrimary),
                  onPressed: () => Navigator.maybePop(context),
                ),
                const SizedBox(width: 2),
              ],
              Expanded(
                child: Semantics(
                  header: true,
                  label: 'AquaFlow, $section',
                  excludeSemantics: true,
                  child: Row(
                    children: [
                      Image.asset(
                        'assets/images/logo.png',
                        height: showBack ? 28 : 32,
                        fit: BoxFit.contain,
                        errorBuilder: (ctx, _, __) => const Icon(
                          Icons.water_drop_rounded,
                          color: AquaFlowColors.primaryContainer,
                          size: 28,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              'AquaFlow',
                              style: GoogleFonts.dmSans(
                                color: AquaFlowColors.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                                height: 1.1,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              section,
                              style: GoogleFonts.dmSans(
                                color: AquaFlowColors.textSecondary,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.0,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              ...actions,
              if (!showBack) ...[
                const _NotificationBellButton(),
                const SizedBox(width: 2),
                const _ProfileAvatarButton(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Bell that opens the Notification Center, with an unread-count badge.
class _NotificationBellButton extends StatelessWidget {
  const _NotificationBellButton();

  @override
  Widget build(BuildContext context) {
    final unread = maybeWatch<NotificationCenterProvider>(context)?.unreadCount ?? 0;
    final label = unread == 0
        ? 'Notifications'
        : 'Notifications, ${pluralize(unread, 'unread alert')}';

    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: IconButton(
        tooltip: 'Notifications',
        onPressed: () {
          HapticFeedback.selectionClick();
          Navigator.pushNamed(context, '/notifications');
        },
        icon: Badge(
          isLabelVisible: unread > 0,
          backgroundColor: AquaFlowColors.dangerRed,
          label: Text(unread > 9 ? '9+' : '$unread'),
          child: Icon(
            unread > 0
                ? Icons.notifications_active_outlined
                : Icons.notifications_none_rounded,
            color: AquaFlowColors.textPrimary,
            size: 24,
          ),
        ),
      ),
    );
  }
}

class _ProfileAvatarButton extends StatelessWidget {
  const _ProfileAvatarButton();

  @override
  Widget build(BuildContext context) {
    final username = maybeWatch<AuthProvider>(context)?.user?.username;
    final initials = userInitials(username, fallback: 'A');

    return Tooltip(
      message: 'Profile & settings',
      child: Semantics(
        button: true,
        label: 'Open profile and settings',
        excludeSemantics: true,
        child: InkResponse(
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.pushNamed(context, '/settings');
          },
          radius: 24,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: AquaFlowColors.primary,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Text(
                    initials,
                    style: GoogleFonts.bricolageGrotesque(
                      color: Colors.white,
                      fontSize: initials.length > 1 ? 13 : 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
