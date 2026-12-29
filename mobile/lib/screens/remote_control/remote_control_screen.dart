// lib/screens/remote_control/remote_control_screen.dart
// AquaFlow Remote Hardware Motor Control (Stitch UI 2.0 Warm Porcelain)

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme_config.dart';
import '../../config/app_constants.dart';
import '../../models/pump_command.dart';
import '../../providers/auth_provider.dart';
import '../../providers/control_provider.dart';
import '../../providers/dashboard_provider.dart';
import '../../widgets/aquaflow_background.dart';
import '../../widgets/aquaflow_header.dart';

class RemoteControlScreen extends StatefulWidget {
  const RemoteControlScreen({super.key});

  @override
  State<RemoteControlScreen> createState() => _RemoteControlScreenState();
}

class _RemoteControlScreenState extends State<RemoteControlScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;
  int _lastConfirmedSequence = 0;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 0.6, end: 1.0)
        .animate(CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut));

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controlProvider = context.read<ControlProvider>();
      final dashProvider = context.read<DashboardProvider>();
      final authProvider = context.read<AuthProvider>();

      _lastConfirmedSequence = controlProvider.confirmedSequence;
      controlProvider.setCanControl(authProvider.user != null);
      // Never feed the offline MockData fallback into the relay module.
      if (dashProvider.currentReading != null &&
          !dashProvider.isShowingSimulatedData) {
        controlProvider.updateFromReading(dashProvider.currentReading!);
      }
      controlProvider.refreshAlerts();
    });
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ControlProvider>();
    final dashboardProvider = context.watch<DashboardProvider>();
    final authProvider = context.watch<AuthProvider>();
    final canControl = authProvider.user != null;

    // Keep sign-in flag and latest telemetry synced with ControlProvider
    if (provider.canControl != canControl) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.read<ControlProvider>().setCanControl(canControl);
        }
      });
    }

    final dashReading = dashboardProvider.isShowingSimulatedData
        ? null
        : dashboardProvider.currentReading;
    if (dashReading != null &&
        (provider.latestReading == null ||
            provider.latestReading!.id != dashReading.id)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.read<ControlProvider>().updateFromReading(dashReading);
        }
      });
    }

    // Refresh dashboard telemetry after a confirmed command so hero gauge agrees
    if (provider.confirmedSequence != _lastConfirmedSequence) {
      _lastConfirmedSequence = provider.confirmedSequence;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.read<DashboardProvider>().fetchCurrentReading();
        }
      });
    }

    return Scaffold(
      backgroundColor: AquaFlowColors.background,
      appBar: const AquaFlowHeader(section: 'CONTROL'),
      body: AquaFlowBackground(
        child: RefreshIndicator(
          // Pull to refresh: same calls the screen already makes on open
          // (latest telemetry + trip alerts), no new endpoints.
          onRefresh: () async {
            HapticFeedback.lightImpact();
            final dash = context.read<DashboardProvider>();
            final control = context.read<ControlProvider>();
            await Future.wait([
              dash.fetchCurrentReading(),
              control.refreshAlerts(),
            ]);
          },
          color: AquaFlowColors.primaryContainer,
          backgroundColor: AquaFlowColors.surfaceCard,
          child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(left: 20, right: 20, top: 16, bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Sub-bar Header Context with Dynamic ESP32 Connectivity Badge
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                'Remote Control',
                                style: GoogleFonts.bricolageGrotesque(
                                  color: AquaFlowColors.textPrimary,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.2,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _buildDeviceStatusBadge(provider),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          provider.deviceStatus == DeviceOnlineStatus.offline
                              ? provider.lastSeenText
                              : 'Manual overrides & safety protocol telemetry',
                          style: GoogleFonts.dmSans(
                            color: provider.deviceStatus == DeviceOnlineStatus.offline
                                ? AquaFlowColors.dangerRed
                                : AquaFlowColors.textSecondary,
                            fontSize: 12,
                            fontWeight: provider.deviceStatus == DeviceOnlineStatus.offline
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Realtime / Last-Known Physical Motor Status Card
              _buildMotorStatusCard(provider),
              const SizedBox(height: 16),

              // Hardware Override Command Card
              _buildCommandCard(context, provider, canControl),
              const SizedBox(height: 16),

              // Last Command Status Note
              if (provider.lastCommand != null) ...[
                _buildLastCommandCard(provider),
                const SizedBox(height: 16),
              ],

              // Auto-Control Safety Settings Card
              _buildAutoControlCard(),
              const SizedBox(height: 12),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Widget _buildDeviceStatusBadge(ControlProvider provider) {
    final Color bg;
    final Color fg;
    final String label;

    switch (provider.deviceStatus) {
      case DeviceOnlineStatus.online:
        bg = AquaFlowColors.safeGreenTint;
        fg = AquaFlowColors.safeGreen;
        label = 'ONLINE';
        break;
      case DeviceOnlineStatus.offline:
        bg = AquaFlowColors.dangerRedTint;
        fg = AquaFlowColors.dangerRed;
        label = 'OFFLINE';
        break;
      case DeviceOnlineStatus.checking:
        bg = AquaFlowColors.surfaceContainerHigh;
        fg = AquaFlowColors.textSecondary;
        label = 'CHECKING';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: fg,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: GoogleFonts.dmSans(
              color: fg,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMotorStatusCard(ControlProvider provider) {
    final isRunning = provider.currentPumpState;
    final isOffline = provider.deviceStatus != DeviceOnlineStatus.online;

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: AquaFlowColors.surfaceCard,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
        boxShadow: const [
          BoxShadow(color: Color(0x060F1D23), blurRadius: 10, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  isOffline ? 'LAST KNOWN MOTOR STATUS' : 'CURRENT MOTOR STATUS',
                  style: GoogleFonts.dmSans(
                    color: AquaFlowColors.textSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isOffline
                      ? AquaFlowColors.warningOrangeTint
                      : AquaFlowColors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(9999),
                ),
                child: Row(
                  children: [
                    AnimatedBuilder(
                      animation: _pulseAnimation,
                      builder: (ctx, _) => Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: isOffline
                              ? AquaFlowColors.warningOrange
                              : (isRunning
                                  ? AquaFlowColors.secondary
                                  : AquaFlowColors.outline),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isOffline ? 'Last Known' : 'Relay Status',
                      style: GoogleFonts.dmSans(
                        color: isOffline
                            ? const Color(0xFF8A5A00)
                            : AquaFlowColors.secondary,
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

          // Dynamic Status Banner Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isRunning ? 'RUNNING' : 'STOPPED',
                      style: GoogleFonts.bricolageGrotesque(
                        color: isRunning
                            ? AquaFlowColors.secondary
                            : AquaFlowColors.dangerRed,
                        fontSize: 32,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.5,
                        height: 1.0,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isOffline
                          ? (isRunning
                              ? 'Pump was ON (last known) • ${provider.lastSeenText}'
                              : 'Pump was OFF (last known) • ${provider.lastSeenText}')
                          : (isRunning
                              ? 'Pump is ON (Main Relay Active)'
                              : 'Pump is OFF (Standby)'),
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: isRunning
                      ? AquaFlowColors.secondaryContainer
                      : AquaFlowColors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  isRunning ? Icons.autorenew : Icons.power_settings_new,
                  color: isRunning
                      ? AquaFlowColors.onSecondaryContainer
                      : AquaFlowColors.textSecondary,
                  size: 26,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCommandCard(
    BuildContext context,
    ControlProvider provider,
    bool canControl,
  ) {
    final onReason = provider.blockReasonFor('ON', canControl: canControl);
    final offReason = provider.blockReasonFor('OFF', canControl: canControl);
    final canPressOn =
        canControl && !provider.isBusy && !provider.isInCooldown && onReason == null;
    final canPressOff =
        canControl && !provider.isBusy && !provider.isInCooldown && offReason == null;

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: AquaFlowColors.surfaceCard,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
        boxShadow: const [
          BoxShadow(color: Color(0x060F1D23), blurRadius: 10, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hardware Override Command',
                      style: GoogleFonts.bricolageGrotesque(
                        color: AquaFlowColors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Send manual pump override commands to ESP32',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.sensors, color: AquaFlowColors.primaryContainer, size: 20),
            ],
          ),
          const SizedBox(height: 16),

          // Signed-out View-Only Notice (normally unreachable behind the login screen)
          if (!canControl) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: AquaFlowColors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AquaFlowColors.borderSubtle),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.lock_outline_rounded,
                    color: AquaFlowColors.primary,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Sign in to control the pump',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Command Action Buttons (Turn ON & Turn OFF)
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 52,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AquaFlowColors.secondary,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: AquaFlowColors.surfaceContainerHighest,
                      disabledForegroundColor: AquaFlowColors.textMuted,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: canPressOn
                        ? () => _confirmAndSend(context, provider, 'ON')
                        : null,
                    icon: const Icon(Icons.power_settings_new, size: 20),
                    label: Text(
                      'Turn ON',
                      style: GoogleFonts.dmSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 52,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AquaFlowColors.dangerRed,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: AquaFlowColors.surfaceContainerHighest,
                      disabledForegroundColor: AquaFlowColors.textMuted,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: canPressOff
                        ? () => _confirmAndSend(context, provider, 'OFF')
                        : null,
                    icon: const Icon(Icons.power_off, size: 20),
                    label: Text(
                      'Turn OFF',
                      style: GoogleFonts.dmSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),

          // Inline block reason directly under buttons when ON is blocked by a safety guard
          if (canControl && onReason != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AquaFlowColors.warningOrangeTint,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AquaFlowColors.warningOrange.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline_rounded,
                    color: AquaFlowColors.warningOrange,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      onReason,
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFF8A5A00),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 16),

          // State Feedback Container
          _buildStateFeedback(context, provider, canControl),
        ],
      ),
    );
  }

  Widget _buildStateFeedback(
    BuildContext context,
    ControlProvider provider,
    bool canControl,
  ) {
    switch (provider.commandState) {
      case CommandState.sending:
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AquaFlowColors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  color: AquaFlowColors.primaryContainer,
                  strokeWidth: 2.2,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Transmitting override request...',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Sending command to backend API...',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

      case CommandState.waiting:
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AquaFlowColors.primaryFixed.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  color: AquaFlowColors.primary,
                  strokeWidth: 2.2,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            'Awaiting pump state confirmation...',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${provider.pollSeconds}s',
                          style: GoogleFonts.bricolageGrotesque(
                            color: AquaFlowColors.primary,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      'Checking for an ESP32 acknowledgement and live pump state...',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

      case CommandState.queuedOffline:
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AquaFlowColors.warningOrangeTint,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: AquaFlowColors.warningOrange.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    color: AquaFlowColors.warningOrange,
                    strokeWidth: 2.2,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            'Command Queued (Device Offline)',
                            style: GoogleFonts.dmSans(
                              color: const Color(0xFF8A5A00),
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${provider.pollSeconds}s',
                          style: GoogleFonts.bricolageGrotesque(
                            color: const Color(0xFF8A5A00),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      ControlProvider.queuedOfflineMessage,
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFF8A5A00),
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

      case CommandState.observed:
        final cmdLabel = provider.lastCommand?.command ?? '';
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AquaFlowColors.primaryFixed.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: AquaFlowColors.primary.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.sensors_rounded,
                color: AquaFlowColors.primary,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pump $cmdLabel Seen in Live Readings',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'The sensor data changed after ${provider.confirmedElapsedSeconds}s. The ESP32 has not acknowledged this command.',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textPrimary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

      case CommandState.confirmed:
        final cmdLabel = provider.lastCommand?.command ?? '';
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AquaFlowColors.safeGreenTint,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: AquaFlowColors.safeGreen.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: AquaFlowColors.safeGreen,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Command Confirmed',
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFF0F4A2C),
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Pump $cmdLabel acknowledged by the ESP32 in ${provider.confirmedElapsedSeconds}s.',
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFF0F4A2C),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

      case CommandState.rejected:
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AquaFlowColors.errorContainer,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.block_rounded,
                    color: AquaFlowColors.error,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Command Rejected',
                    style: GoogleFonts.dmSans(
                      color: AquaFlowColors.onErrorContainer,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                provider.rejectionReason ??
                    'Command was rejected by the device safety guard.',
                style: GoogleFonts.dmSans(
                  color: AquaFlowColors.onErrorContainer,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => provider.resetCommandState(),
                  child: Text(
                    'Dismiss',
                    style: GoogleFonts.dmSans(
                      color: AquaFlowColors.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

      case CommandState.timedOut:
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AquaFlowColors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.timer_off_outlined,
                    color: AquaFlowColors.textPrimary,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'No Hardware Confirmation',
                    style: GoogleFonts.dmSans(
                      color: AquaFlowColors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                provider.errorMessage ?? ControlProvider.timeoutMessage,
                style: GoogleFonts.dmSans(
                  color: AquaFlowColors.textSecondary,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => provider.resetCommandState(),
                    child: Text(
                      'Dismiss',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (canControl && provider.pendingCommand != null) ...[
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () {
                        final cmd = provider.pendingCommand!;
                        provider.resetCommandState();
                        provider.sendPumpCommand(cmd, canControl: canControl);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AquaFlowColors.primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        'Retry',
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );

      case CommandState.failed:
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AquaFlowColors.errorContainer,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.warning_rounded,
                    color: AquaFlowColors.error,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Command Failed',
                          style: GoogleFonts.dmSans(
                            color: AquaFlowColors.onErrorContainer,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          provider.errorMessage ??
                              'Command transmission failed. Please retry.',
                          style: GoogleFonts.dmSans(
                            color: AquaFlowColors.onErrorContainer,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => provider.resetCommandState(),
                    child: Text(
                      'Dismiss',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.onErrorContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (canControl && provider.pendingCommand != null) ...[
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () {
                        final cmd = provider.pendingCommand!;
                        provider.resetCommandState();
                        provider.sendPumpCommand(cmd, canControl: canControl);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AquaFlowColors.error,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        'Retry',
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );

      case CommandState.blocked:
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AquaFlowColors.warningOrangeTint,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.shield_outlined,
                    color: AquaFlowColors.warningOrange,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Command Blocked',
                          style: GoogleFonts.dmSans(
                            color: const Color(0xFF8A5A00),
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          provider.blockReason ??
                              'Command blocked by safety rules.',
                          style: GoogleFonts.dmSans(
                            color: const Color(0xFF8A5A00),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => provider.resetCommandState(),
                  child: Text(
                    'Dismiss',
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF8A5A00),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

      case CommandState.idle:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AquaFlowColors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.info_outline_rounded,
                color: AquaFlowColors.secondary,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Commands are queued on the server. "Confirmed" appears only when the ESP32 acknowledges the command.',
                  style: GoogleFonts.dmSans(
                    color: AquaFlowColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        );
    }
  }

  Widget _buildLastCommandCard(ControlProvider provider) {
    final last = provider.lastCommand!;
    final statusLabel = last.relayConfirmed
        ? 'Confirmed'
        : switch (last.status) {
            PumpCommandStatus.rejected => 'Rejected',
            PumpCommandStatus.expired => 'Not confirmed',
            PumpCommandStatus.observed => 'Seen in readings, no relay ACK',
            _ => 'Pending',
          };

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AquaFlowColors.surfaceCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
      ),
      child: Row(
        children: [
          const Icon(Icons.history, color: AquaFlowColors.textMuted, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Last Command Dispatched',
                  style: GoogleFonts.dmSans(
                    color: AquaFlowColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  'Turn ${last.command} at ${last.queuedAt.hour.toString().padLeft(2, '0')}:${last.queuedAt.minute.toString().padLeft(2, '0')} • Status: $statusLabel',
                  style: GoogleFonts.dmSans(
                    color: AquaFlowColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmAndSend(
    BuildContext context,
    ControlProvider provider,
    String command,
  ) async {
    // Start the Turn ON safety check (trip alerts) while the user reads the
    // dialog, so sending does not wait ~3 s for it afterwards.
    if (command == 'ON') provider.prefetchSafetyChecks();
    final isOffline = !provider.isDeviceOnline;
    final bodyText = isOffline && command == 'OFF'
        ? 'The ESP32 is currently offline. Are you sure you want to queue a Turn OFF command?\n\n'
            'It will only take effect if the device comes back online.'
        : 'Are you sure you want to turn the pump $command?\n\n'
            'The command will be queued for the ESP32. It is only shown as confirmed if the ESP32 acknowledges it.';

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
          'Turn Pump $command?',
          style: GoogleFonts.bricolageGrotesque(
            color: AquaFlowColors.textPrimary,
            fontWeight: FontWeight.w600,
            fontSize: 20,
          ),
        ),
        content: Text(
          bodyText,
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
              backgroundColor: command == 'ON'
                  ? AquaFlowColors.secondary
                  : AquaFlowColors.dangerRed,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              elevation: 0,
            ),
            child: Text(
              'Turn $command',
              style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      HapticFeedback.mediumImpact();
      // Use the provider's live sign-in flag (synced from AuthProvider) instead
      // of hard-coding it, so a logout while the dialog was open
      // cannot bypass the role check.
      provider.sendPumpCommand(command);
    }
  }

  Widget _buildAutoControlCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AquaFlowColors.surfaceCard,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: AquaFlowColors.borderSubtle,
          width: 1,
        ),
        boxShadow: const [
          BoxShadow(color: Color(0x060F1D23), blurRadius: 8, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: AquaFlowColors.warningOrangeTint,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.shield_outlined,
                  color: AquaFlowColors.warningOrange,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Auto-Control Safety Settings',
                  style: GoogleFonts.bricolageGrotesque(
                    color: AquaFlowColors.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            '• The pump will automatically shut OFF when water reaches ${AquaFlowConstants.pumpAutoOffLevel.toStringAsFixed(0)}%.\n'
            '• The pump will automatically start ON when water drops below ${AquaFlowConstants.pumpAutoOnLevel.toStringAsFixed(0)}%.\n'
            '• The pump will automatically shut OFF if TDS exceeds 800 ppm to protect health.\n'
            '• Any manual override command expires after 30 minutes for safety.',
            style: GoogleFonts.dmSans(
              color: AquaFlowColors.textSecondary,
              fontSize: 13,
              height: 1.55,
            ),
          ),
        ],
      ),
    );
  }
}
