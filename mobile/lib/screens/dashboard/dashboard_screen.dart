// lib/screens/dashboard/dashboard_screen.dart
// AquaFlow Home Dashboard (Stitch UI 2.0 Warm Porcelain)

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme_config.dart';
import '../../config/app_constants.dart';
import '../../providers/dashboard_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/control_provider.dart';
import '../../widgets/water_tank_gauge.dart';
import '../../widgets/refresh_timer_widget.dart';
import '../../widgets/loading_shimmer.dart';
import '../../widgets/aquaflow_background.dart';
import '../../widgets/aquaflow_header.dart';
import '../../services/notification_service.dart';
import '../../services/alert_monitor_service.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;
  int? _lastProcessedReadingId;
  int _lastConfirmedSequence = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        NotificationService.requestNotificationPermission();
        AlertMonitorService.promptBatteryOptimizationIfNeeded(context);
        context.read<DashboardProvider>().startAutoRefresh();

        final dashProvider = context.read<DashboardProvider>();
        final controlProvider = context.read<ControlProvider>();
        final authProvider = context.read<AuthProvider>();
        _lastConfirmedSequence = controlProvider.confirmedSequence;
        controlProvider.setCanControl(authProvider.user != null);
        // Never feed the offline MockData fallback into the relay module.
        if (dashProvider.currentReading != null &&
            !dashProvider.isShowingSimulatedData) {
          controlProvider.updateFromReading(dashProvider.currentReading!);
        }
      }
    });

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 0.5, end: 1.0)
        .animate(CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pulseController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (mounted) {
        context.read<DashboardProvider>().onAppResume();
      }
    }
  }

  String _getGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<DashboardProvider>();
    final authProvider = context.watch<AuthProvider>();
    final controlProvider = context.watch<ControlProvider>();
    final reading = provider.currentReading;

    final canControl = authProvider.user != null;
    if (controlProvider.canControl != canControl) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.read<ControlProvider>().setCanControl(canControl);
        }
      });
    }

    if (reading != null &&
        !provider.isShowingSimulatedData &&
        reading.id != _lastProcessedReadingId) {
      _lastProcessedReadingId = reading.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.read<ControlProvider>().updateFromReading(reading);
        }
      });
    }

    if (controlProvider.confirmedSequence != _lastConfirmedSequence) {
      _lastConfirmedSequence = controlProvider.confirmedSequence;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.read<DashboardProvider>().fetchCurrentReading();
        }
      });
    }

    final username = authProvider.user?.username ?? 'Faraz';
    final initial = username.isNotEmpty ? username[0].toUpperCase() : 'F';

    return Scaffold(
      backgroundColor: AquaFlowColors.background,
      appBar: const AquaFlowHeader(section: 'HOME'),
      body: AquaFlowBackground(
        // Show the skeleton until the first reading (live or offline fallback)
        // exists, instead of rendering made-up placeholder values.
        child: reading == null
            ? _buildLoadingState()
            : RefreshIndicator(
                onRefresh: () {
                  HapticFeedback.lightImpact();
                  return provider.fetchCurrentReading();
                },
                color: AquaFlowColors.primaryContainer,
                backgroundColor: AquaFlowColors.surfaceCard,
                child: _buildContent(context, provider, controlProvider, reading, username, initial),
              ),
      ),
    );
  }

  Widget _buildLoadingState() {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: const [
          LoadingShimmer(height: 260, borderRadius: 22),
          SizedBox(height: 16),
          LoadingShimmer(height: 160, borderRadius: 22),
          SizedBox(height: 16),
          LoadingShimmer(height: 100, borderRadius: 22),
        ],
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    DashboardProvider provider,
    ControlProvider controlProvider,
    dynamic reading,
    String username,
    String initial,
  ) {
    final pct = reading?.waterLevelPercent ?? 0.0;
    String waterStatusText = 'Checking reservoir...';
    Color statusBadgeBg = AquaFlowColors.safeGreenTint;
    Color statusBadgeColor = AquaFlowColors.safeGreen;
    String statusBadgeLabel = 'Optimal Flow';

    if (reading != null) {
      if (reading.pumpState) {
        waterStatusText = 'Pumping water now...';
        statusBadgeBg = AquaFlowColors.primaryFixed;
        statusBadgeColor = AquaFlowColors.primary;
        statusBadgeLabel = 'Inlet Active';
      } else if (pct < AquaFlowConstants.warningLowLevel) {
        waterStatusText = 'Low water warning!';
        statusBadgeBg = AquaFlowColors.dangerRedTint;
        statusBadgeColor = AquaFlowColors.dangerRed;
        statusBadgeLabel = 'Refill Needed';
      } else if (pct >= AquaFlowConstants.pumpAutoOffLevel) {
        waterStatusText = 'Rooftop tank completely filled';
        statusBadgeBg = AquaFlowColors.safeGreenTint;
        statusBadgeColor = AquaFlowColors.safeGreen;
        statusBadgeLabel = 'Full Reserve';
      } else {
        waterStatusText = 'Your tank has plenty of water';
        statusBadgeBg = AquaFlowColors.safeGreenTint;
        statusBadgeColor = AquaFlowColors.safeGreen;
        statusBadgeLabel = 'Optimal Flow';
      }
    }

    final qualityScore = reading?.qualityScore ?? 92;
    final tdsPpm = reading?.tdsPpm ?? 245.0;
    final turbidityNtu = reading?.turbidityNtu ?? 1.2;
    final tempC = reading?.temperatureCelsius ?? 24.5;

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(left: 20, right: 20, top: 16, bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Greeting Row
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_getGreeting()}, $username',
                style: GoogleFonts.bricolageGrotesque(
                  color: AquaFlowColors.textPrimary,
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.3,
                ),
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                'Smart Water Monitor',
                style: GoogleFonts.dmSans(
                  color: AquaFlowColors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Amber Server Wakeup Banner (if error or unreachable)
          if (provider.errorMessage != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AquaFlowColors.warningOrangeTint, // #FBEFD6
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AquaFlowColors.warningOrange.withValues(alpha: 0.3),
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    color: AquaFlowColors.warningOrange,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      provider.errorMessage!,
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFF8A5A00),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        height: 1.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Hero Water Gauge Vessel Card
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: AquaFlowColors.surfaceCard,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: AquaFlowColors.borderSubtle,
                width: 1,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x060F1D23),
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              children: [
                // Circular Physical Gauge Frame
                Center(
                  child: WaterTankGauge(
                    percentage: pct,
                    size: 210,
                  ),
                ),
                const SizedBox(height: 18),

                // Gauge Status Heading
                Text(
                  waterStatusText,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.bricolageGrotesque(
                    color: AquaFlowColors.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 8),

                // Telemetry Chip
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: statusBadgeBg,
                    borderRadius: BorderRadius.circular(9999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: statusBadgeColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        statusBadgeLabel,
                        style: GoogleFonts.dmSans(
                          color: statusBadgeColor,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ),
                // Honest freshness hint: when the ESP32 has stopped reporting,
                // say the numbers above are the last known values.
                if (controlProvider.deviceStatus == DeviceOnlineStatus.offline &&
                    !provider.isShowingSimulatedData) ...[
                  const SizedBox(height: 10),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.history_toggle_off_rounded,
                        size: 14,
                        color: AquaFlowColors.textMuted,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          'Sensor offline · ${controlProvider.lastSeenText}',
                          style: GoogleFonts.dmSans(
                            color: AquaFlowColors.textMuted,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Asymmetric Bento Grid Section
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Left Tall Card: Water Quality
              Expanded(
                child: Container(
                  height: 218,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AquaFlowColors.surfaceCard,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: AquaFlowColors.borderSubtle,
                      width: 1,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x060F1D23),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: AquaFlowColors.surfaceContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.water_drop,
                              color: AquaFlowColors.primaryContainer,
                              size: 18,
                            ),
                          ),
                          Text(
                            qualityScore >= 80
                                ? 'Clean'
                                : (qualityScore >= 60 ? 'Fair' : 'Poor'),
                            style: GoogleFonts.dmSans(
                              color: AquaFlowConstants.getQualityScoreColor(qualityScore),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'WATER QUALITY',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textSecondary,
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.8,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                '$qualityScore',
                                style: GoogleFonts.bricolageGrotesque(
                                  color: AquaFlowColors.textPrimary,
                                  fontSize: 30,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              Text(
                                '/100',
                                style: GoogleFonts.dmSans(
                                  color: AquaFlowColors.textSecondary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            'Purity Index',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textMuted,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: AquaFlowConstants.getTdsColor(tdsPpm),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${tdsPpm.toStringAsFixed(0)} ppm · ${AquaFlowConstants.getTdsLabel(tdsPpm)}',
                              style: GoogleFonts.dmSans(
                                color: AquaFlowColors.textPrimary,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),

              // Right Stacked Cards: Clarity & Temperature
              Expanded(
                child: SizedBox(
                  height: 218,
                  child: Column(
                    children: [
                      // Clarity Card
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            color: AquaFlowColors.surfaceCard,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: AquaFlowColors.borderSubtle,
                              width: 1,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x060F1D23),
                                blurRadius: 6,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'CLARITY',
                                    style: GoogleFonts.dmSans(
                                      color: AquaFlowColors.textSecondary,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: AquaFlowConstants.getTurbidityColor(turbidityNtu),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    turbidityNtu.toStringAsFixed(1),
                                    style: GoogleFonts.bricolageGrotesque(
                                      color: AquaFlowColors.textPrimary,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    'NTU',
                                    style: GoogleFonts.dmSans(
                                      color: AquaFlowColors.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                AquaFlowConstants.getTurbidityLabel(turbidityNtu),
                                style: GoogleFonts.dmSans(
                                  color: AquaFlowColors.textMuted,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Temperature Card
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            color: AquaFlowColors.surfaceCard,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: AquaFlowColors.borderSubtle,
                              width: 1,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x060F1D23),
                                blurRadius: 6,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'TEMP',
                                    style: GoogleFonts.dmSans(
                                      color: AquaFlowColors.textSecondary,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                  const Icon(
                                    Icons.thermostat,
                                    color: AquaFlowColors.primaryContainer,
                                    size: 16,
                                  ),
                                ],
                              ),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    tempC.toStringAsFixed(1),
                                    style: GoogleFonts.bricolageGrotesque(
                                      color: AquaFlowColors.textPrimary,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    '°C',
                                    style: GoogleFonts.dmSans(
                                      color: AquaFlowColors.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                'Current Temp',
                                style: GoogleFonts.dmSans(
                                  color: AquaFlowColors.textMuted,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Quick Pump Control Card (Tactile Porcelain Toggle)
          _buildQuickPumpCard(
            context,
            controlProvider,
            context.read<AuthProvider>().user != null,
          ),
          const SizedBox(height: 16),



          // Bottom Row Status & Timestamp
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: RefreshTimerWidget(
              lastUpdated: provider.lastUpdated,
              onRefreshPressed: () => provider.fetchCurrentReading(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickPumpCard(
    BuildContext context,
    ControlProvider controlProvider,
    bool canControl,
  ) {
    final targetState = !controlProvider.currentPumpState;
    final targetCmd = targetState ? 'ON' : 'OFF';
    final targetBlockReason =
        controlProvider.blockReasonFor(targetCmd, canControl: canControl);
    final isToggleEnabled = canControl &&
        !controlProvider.isBusy &&
        !controlProvider.isInCooldown &&
        targetBlockReason == null;
    final isOffline = controlProvider.deviceStatus != DeviceOnlineStatus.online;

    final Color devicePillBg;
    final Color devicePillFg;
    final String devicePillLabel;
    switch (controlProvider.deviceStatus) {
      case DeviceOnlineStatus.online:
        devicePillBg = AquaFlowColors.safeGreenTint;
        devicePillFg = AquaFlowColors.safeGreen;
        devicePillLabel = 'ONLINE';
        break;
      case DeviceOnlineStatus.offline:
        devicePillBg = AquaFlowColors.dangerRedTint;
        devicePillFg = AquaFlowColors.dangerRed;
        devicePillLabel = 'OFFLINE';
        break;
      case DeviceOnlineStatus.checking:
        devicePillBg = AquaFlowColors.surfaceContainerHigh;
        devicePillFg = AquaFlowColors.textSecondary;
        devicePillLabel = 'CHECKING';
        break;
    }

    String headline;
    if (controlProvider.commandState == CommandState.sending) {
      headline = 'Sending command...';
    } else if (controlProvider.commandState == CommandState.waiting) {
      headline = 'Waiting for the ESP32 (${controlProvider.pollSeconds}s)...';
    } else if (controlProvider.commandState == CommandState.queuedOffline) {
      headline = 'Device offline - command queued';
    } else if (controlProvider.currentPumpState) {
      headline = isOffline ? 'Pump ON (last known)' : 'Pumping water now...';
    } else {
      headline = isOffline
          ? 'Pump OFF (last known)'
          : (canControl ? 'Tap to start the water pump' : 'Pump is currently OFF');
    }

    String subtitle;
    if (controlProvider.commandState == CommandState.confirmed) {
      subtitle =
          'Confirmed by the ESP32 in ${controlProvider.confirmedElapsedSeconds}s';
    } else if (controlProvider.commandState == CommandState.observed) {
      subtitle =
          'Seen in live readings · not acknowledged by the ESP32';
    } else if (controlProvider.commandState == CommandState.failed ||
        controlProvider.commandState == CommandState.timedOut) {
      subtitle = controlProvider.errorMessage ?? 'Command did not complete';
    } else if (controlProvider.commandState == CommandState.rejected) {
      subtitle = controlProvider.rejectionReason ?? 'Command rejected';
    } else if (canControl && targetBlockReason != null) {
      subtitle = targetBlockReason;
    } else if (isOffline) {
      subtitle = controlProvider.lastSeenText;
    } else {
      subtitle = controlProvider.currentPumpState
          ? 'Pumping water into reservoir'
          : 'Idle standby · System ready';
    }

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: AquaFlowColors.surfaceCard,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: AquaFlowColors.borderSubtle,
          width: 1,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x060F1D23),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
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
                    Row(
                      children: [
                        AnimatedBuilder(
                          animation: _pulseAnimation,
                          builder: (ctx, _) {
                            final statusColor = controlProvider.currentPumpState
                                ? AquaFlowColors.safeGreen
                                : AquaFlowColors.outline;
                            return Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            );
                          },
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'INLET HARDWARE',
                          style: GoogleFonts.dmSans(
                            color: AquaFlowColors.textSecondary,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      headline,
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontSize: 12,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),

              // Signed-in user: Toggle switch (with busy spinner & safety disable)
              // Signed out: Read-only status pill (no toggle)
              if (!canControl)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: controlProvider.currentPumpState
                        ? AquaFlowColors.secondaryContainer
                        : AquaFlowColors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(9999),
                  ),
                  child: Text(
                    controlProvider.currentPumpState ? 'ON • View Only' : 'OFF • View Only',
                    style: GoogleFonts.dmSans(
                      color: controlProvider.currentPumpState
                          ? AquaFlowColors.onSecondaryContainer
                          : AquaFlowColors.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              else if (controlProvider.isBusy)
                const SizedBox(
                  width: 30,
                  height: 30,
                  child: CircularProgressIndicator(
                    color: AquaFlowColors.primaryContainer,
                    strokeWidth: 2.5,
                  ),
                )
              else
                Opacity(
                  opacity: isToggleEnabled ? 1.0 : 0.45,
                  child: GestureDetector(
                    onTap: isToggleEnabled
                        ? () => _togglePump(
                              context,
                              controlProvider,
                              targetState,
                            )
                        : null,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 52,
                      height: 30,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: controlProvider.currentPumpState
                            ? AquaFlowColors.secondary
                            : AquaFlowColors.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(9999),
                      ),
                      child: AnimatedAlign(
                        duration: const Duration(milliseconds: 200),
                        alignment: controlProvider.currentPumpState
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Color(0x260F1D23),
                                blurRadius: 4,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: AquaFlowColors.borderSubtle),
          const SizedBox(height: 14),

          // Sub-row: Truthful ESP32 Online / Offline Telemetry Status Pill
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Icon(
                      controlProvider.deviceStatus == DeviceOnlineStatus.online
                          ? Icons.sensors
                          : Icons.sensors_off,
                      color: AquaFlowColors.textSecondary,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        controlProvider.deviceStatus == DeviceOnlineStatus.offline
                            ? 'ESP32 · ${controlProvider.lastSeenText}'
                            : 'ESP32 Hardware Link',
                        style: GoogleFonts.dmSans(
                          color: AquaFlowColors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: devicePillBg,
                  borderRadius: BorderRadius.circular(9999),
                ),
                child: Text(
                  devicePillLabel,
                  style: GoogleFonts.dmSans(
                    color: devicePillFg,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _togglePump(BuildContext context, ControlProvider provider, bool targetState) async {
    final command = targetState ? 'ON' : 'OFF';
    // Start the Turn ON safety check while the confirmation dialog is open.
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
              backgroundColor: targetState ? AquaFlowColors.secondary : AquaFlowColors.dangerRed,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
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
}
