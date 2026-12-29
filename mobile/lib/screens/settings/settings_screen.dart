// lib/screens/settings/settings_screen.dart
// AquaFlow System Settings & Hardware Diagnostics (Stitch UI 2.0 Warm Porcelain)

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme_config.dart';
import '../../config/api_config.dart';
import '../../providers/settings_provider.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/aquaflow_background.dart';
import '../../widgets/aquaflow_header.dart';
import '../../config/app_info.dart';
import '../../providers/control_provider.dart';
import '../../providers/dashboard_provider.dart';
import '../../utils/formatters.dart';
import '../../utils/provider_utils.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with SingleTickerProviderStateMixin {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SettingsProvider>();
    final authProvider = context.watch<AuthProvider>();

    final user = authProvider.user;
    final username = user?.username ?? 'Syed Faraz Ahmad';
    final email = user?.email ?? 'user@example.com';
    // Least privilege when no user is loaded (display only).
    final isAdmin = user?.isAdmin ?? false;

    // "admin" -> "A", "Syed Faraz" -> "SF" (previously "admin" showed "AA").
    final initials = userInitials(username, fallback: 'A');

    // Real connectivity state instead of hard-coded "Online"/"ESP32 Connected".
    final control = maybeWatch<ControlProvider>(context);
    final dash = maybeWatch<DashboardProvider>(context);
    final deviceStatus = control?.deviceStatus ?? DeviceOnlineStatus.checking;
    final Color deviceFg;
    final Color deviceBg;
    final String deviceLabel;
    switch (deviceStatus) {
      case DeviceOnlineStatus.online:
        deviceFg = AquaFlowColors.safeGreen;
        deviceBg = AquaFlowColors.safeGreenTint;
        deviceLabel = 'ESP32 Online';
        break;
      case DeviceOnlineStatus.offline:
        deviceFg = AquaFlowColors.dangerRed;
        deviceBg = AquaFlowColors.dangerRedTint;
        deviceLabel = 'ESP32 Offline';
        break;
      case DeviceOnlineStatus.checking:
        deviceFg = AquaFlowColors.textSecondary;
        deviceBg = AquaFlowColors.surfaceContainerHigh;
        deviceLabel = 'Checking...';
        break;
    }
    final bool? serverReachable = provider.connectionStatus == ConnectionStatus.success
        ? true
        : provider.connectionStatus == ConnectionStatus.failed
            ? false
            : (dash == null || dash.currentReading == null)
                ? null
                : (!dash.isShowingSimulatedData && dash.errorMessage == null);
    final serverLabel = serverReachable == null
        ? 'HTTPS · Checking'
        : (serverReachable ? 'HTTPS · Reachable' : 'HTTPS · Unreachable');
    final serverColor = serverReachable == false
        ? AquaFlowColors.dangerRed
        : AquaFlowColors.secondary;

    return Scaffold(
      backgroundColor: AquaFlowColors.background,
      appBar: const AquaFlowHeader(section: 'SYSTEM SETTINGS', showBack: true),
      body: AquaFlowBackground(
        child: ListView(
          padding: const EdgeInsets.only(left: 20, right: 20, top: 16, bottom: 24),
          children: [
            // Sub-header Bar
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'System Settings',
                        style: GoogleFonts.bricolageGrotesque(
                          color: AquaFlowColors.textPrimary,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                        ),
                      ),
                      Text(
                        'Hardware & App Configuration',
                        style: GoogleFonts.dmSans(
                          color: AquaFlowColors.textSecondary,
                          fontSize: 12,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: deviceBg,
                    borderRadius: BorderRadius.circular(9999),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: deviceFg,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        deviceLabel,
                        style: GoogleFonts.dmSans(
                          color: deviceFg,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // User Profile Section Card
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AquaFlowColors.surfaceCard,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
                boxShadow: const [
                  BoxShadow(color: Color(0x060F1D23), blurRadius: 8, offset: Offset(0, 2)),
                ],
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        decoration: const BoxDecoration(
                          color: AquaFlowColors.secondaryContainer,
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: Text(
                            initials,
                            style: GoogleFonts.bricolageGrotesque(
                              color: AquaFlowColors.onSecondaryContainer,
                              fontSize: 19,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    username,
                                    style: GoogleFonts.bricolageGrotesque(
                                      color: AquaFlowColors.textPrimary,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isAdmin
                                        ? AquaFlowColors.warningOrangeTint
                                        : AquaFlowColors.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(9999),
                                  ),
                                  child: Text(
                                    isAdmin ? 'Admin' : 'Resident',
                                    style: GoogleFonts.dmSans(
                                      color: isAdmin
                                          ? const Color(0xFF8A5A00)
                                          : AquaFlowColors.primary,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              email,
                              style: GoogleFonts.dmSans(color: AquaFlowColors.textSecondary, fontSize: 13),
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Icon(
                                  authProvider.isOfflineSession
                                      ? Icons.cloud_off_rounded
                                      : Icons.verified_user_outlined,
                                  size: 13,
                                  color: authProvider.isOfflineSession
                                      ? AquaFlowColors.warningOrange
                                      : AquaFlowColors.safeGreen,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    authProvider.isOfflineSession
                                        ? 'Offline admin session'
                                        : 'Secured by Firebase Authentication',
                                    style: GoogleFonts.dmSans(
                                      color: AquaFlowColors.textMuted,
                                      fontSize: 11.5,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Divider(height: 1, color: AquaFlowColors.borderSubtle),
                  const SizedBox(height: 12),
                  // Logout Button
                  Align(
                    alignment: Alignment.centerRight,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AquaFlowColors.errorContainer,
                        foregroundColor: AquaFlowColors.onErrorContainer,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      ),
                      onPressed: () => _confirmLogout(context, authProvider),
                      icon: const Icon(Icons.logout, size: 18),
                      label: Text(
                        'Logout Session',
                        style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Live Background Monitoring Card
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AquaFlowColors.surfaceCard,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
                boxShadow: const [
                  BoxShadow(color: Color(0x060F1D23), blurRadius: 8, offset: Offset(0, 2)),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.notifications_active_rounded, color: AquaFlowColors.primaryContainer, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            'Live Background Monitoring',
                            style: GoogleFonts.bricolageGrotesque(
                              color: AquaFlowColors.textPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      Switch.adaptive(
                        value: provider.liveBgMonitoring,
                        activeTrackColor: AquaFlowColors.primaryContainer,
                        onChanged: (val) {
                          provider.setLiveBgMonitoring(val);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Polls backend every 30 seconds for critical water level, TDS, and contamination alerts even when the app is in background or closed.',
                    style: GoogleFonts.dmSans(
                      color: AquaFlowColors.textSecondary,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Hardware & Bridge Connectivity Card
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AquaFlowColors.surfaceCard,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
                boxShadow: const [
                  BoxShadow(color: Color(0x060F1D23), blurRadius: 8, offset: Offset(0, 2)),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            const Icon(Icons.sensors, color: AquaFlowColors.primaryContainer, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Connectivity',
                                style: GoogleFonts.bricolageGrotesque(
                                  color: AquaFlowColors.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: deviceBg,
                          borderRadius: BorderRadius.circular(9999),
                        ),
                        child: Text(
                          control == null || deviceStatus != DeviceOnlineStatus.offline
                              ? deviceLabel
                              : 'ESP32 Offline · ${control.lastSeenText.replaceFirst('Last data: ', '')}',
                          style: GoogleFonts.dmSans(
                            color: deviceFg,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // API Host Row
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AquaFlowColors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'SERVER HOST API',
                              style: GoogleFonts.dmSans(
                                color: AquaFlowColors.textSecondary,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                              ),
                            ),
                            Text(
                              serverLabel,
                              style: GoogleFonts.dmSans(
                                color: serverColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
                          ),
                          child: SelectableText(
                            ApiConfig.baseUrl,
                            style: GoogleFonts.firaCode(
                              color: AquaFlowColors.textPrimary,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // FCM Token Row
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AquaFlowColors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'FCM DEVICE TOKEN',
                              style: GoogleFonts.dmSans(
                                color: AquaFlowColors.textSecondary,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                              ),
                            ),
                            if (_copied)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: AquaFlowColors.safeGreenTint,
                                  borderRadius: BorderRadius.circular(9999),
                                ),
                                child: Text(
                                  'Copied!',
                                  style: GoogleFonts.dmSans(
                                    color: AquaFlowColors.safeGreen,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  provider.fcmToken ?? 'Not registered yet',
                                  style: GoogleFonts.firaCode(
                                    color: provider.fcmToken != null
                                        ? AquaFlowColors.textPrimary
                                        : AquaFlowColors.textMuted,
                                    fontSize: 12,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Copy token',
                                icon: Icon(
                                  Icons.content_copy,
                                  color: provider.fcmToken != null
                                      ? AquaFlowColors.primaryContainer
                                      : AquaFlowColors.outlineVariant,
                                  size: 18,
                                ),
                                onPressed: provider.fcmToken == null
                                    ? null
                                    : () {
                                  HapticFeedback.selectionClick();
                                  Clipboard.setData(ClipboardData(text: provider.fcmToken!));
                                  setState(() => _copied = true);
                                  Future.delayed(const Duration(seconds: 2), () {
                                    if (mounted) setState(() => _copied = false);
                                  });
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // API Diagnostics Section
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AquaFlowColors.primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      onPressed: provider.connectionStatus == ConnectionStatus.testing ? null : () => provider.testConnection(),
                      icon: provider.connectionStatus == ConnectionStatus.testing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi, size: 20),
                      label: Text(
                        provider.connectionStatus == ConnectionStatus.testing ? 'Testing Connection...' : 'Test API Connection',
                        style: GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),

                  // Diagnostics Feedback Banners
                  if (provider.connectionStatus == ConnectionStatus.success ||
                      provider.connectionStatus == ConnectionStatus.failed) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: provider.connectionStatus == ConnectionStatus.success
                            ? AquaFlowColors.safeGreenTint
                            : AquaFlowColors.errorContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            provider.connectionStatus == ConnectionStatus.success ? Icons.check_circle : Icons.error,
                            color: provider.connectionStatus == ConnectionStatus.success ? AquaFlowColors.safeGreen : AquaFlowColors.error,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  provider.connectionStatus == ConnectionStatus.success
                                      ? 'API connection healthy & reachable'
                                      : 'API unreachable / offline',
                                  style: GoogleFonts.dmSans(
                                    color: provider.connectionStatus == ConnectionStatus.success
                                        ? const Color(0xFF0F4A2C)
                                        : AquaFlowColors.onErrorContainer,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (provider.connectionDetails != null)
                                  Text(
                                    provider.connectionDetails!,
                                    style: GoogleFonts.dmSans(
                                      color: provider.connectionStatus == ConnectionStatus.success
                                          ? AquaFlowColors.safeGreen
                                          : AquaFlowColors.error,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Team Credits Card (Stitch UI 2.0)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AquaFlowColors.surfaceCard,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
                boxShadow: const [
                  BoxShadow(color: Color(0x060F1D23), blurRadius: 8, offset: Offset(0, 2)),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.groups, color: AquaFlowColors.primaryContainer, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Final Year Project Team',
                          style: GoogleFonts.bricolageGrotesque(
                            color: AquaFlowColors.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  _buildCreditRow('App Version', AppInfo.displayVersion),
                  const Divider(height: 16, color: AquaFlowColors.borderSubtle),
                  _buildCreditRow('App Lead Developer', 'Syed Faraz Ahmad Shah', '(SP23-BCS-062)'),
                  const Divider(height: 16, color: AquaFlowColors.borderSubtle),
                  _buildCreditRow('IoT Hardware Lead', 'Usman Ali Khan', '(SP23-BCS-064)'),
                  const Divider(height: 16, color: AquaFlowColors.borderSubtle),
                  _buildCreditRow('Backend & ML Expert', 'Uzair Malik', '(SP23-BCS-065)'),
                  const Divider(height: 16, color: AquaFlowColors.borderSubtle),
                  _buildCreditRow('Project Supervisor', 'Ms. Ayesha Irshad'),

                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AquaFlowColors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Department of Computer Science • Smart IoT Water Reservoir & Quality Monitoring System',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCreditRow(String role, String name, [String? sub]) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 4,
          child: Text(
            role,
            style: GoogleFonts.dmSans(color: AquaFlowColors.textSecondary, fontSize: 13),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 6,
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            runSpacing: 2,
            children: [
              Text(
                name,
                textAlign: TextAlign.end,
                style: GoogleFonts.dmSans(color: AquaFlowColors.textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
              ),
              if (sub != null)
                Text(
                  sub,
                  textAlign: TextAlign.end,
                  style: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 11),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _confirmLogout(BuildContext context, AuthProvider authProvider) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AquaFlowColors.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: AquaFlowColors.borderSubtle),
        ),
        title: Text(
          'Logout',
          style: GoogleFonts.bricolageGrotesque(
            color: AquaFlowColors.textPrimary,
            fontWeight: FontWeight.w600,
            fontSize: 20,
          ),
        ),
        content: Text(
          'Are you sure you want to logout of AquaFlow?',
          style: GoogleFonts.dmSans(
            color: AquaFlowColors.textSecondary,
            fontSize: 14,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'Cancel',
              style: GoogleFonts.dmSans(
                color: AquaFlowColors.textMuted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AquaFlowColors.error,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              elevation: 0,
            ),
            child: Text(
              'Logout',
              style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      // Read before the await: this screen is removed once logout completes.
      final control = maybeRead<ControlProvider>(context);
      await authProvider.logout();
      control?.resetForLogout();
      if (context.mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
  }
}
