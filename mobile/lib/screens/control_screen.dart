import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/theme_config.dart';
import '../providers/pump_control_provider.dart';
import '../providers/dashboard_provider.dart';
import '../widgets/control/pump_toggle.dart';
import '../widgets/control/auto_control_status.dart';
import '../widgets/control/command_log.dart';
import '../widgets/control/override_timer.dart';

class ControlScreen extends StatefulWidget {
  const ControlScreen({super.key});

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pumpProvider = context.read<PumpControlProvider>();
      final dashboardProvider = context.read<DashboardProvider>();
      if (dashboardProvider.current != null) {
        pumpProvider.updateFromSensor(dashboardProvider.current!);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        title: const Text(
          'Pump Control',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        centerTitle: true,
      ),
      body: Consumer2<PumpControlProvider, DashboardProvider>(
        builder: (context, pumpProvider, dashboardProvider, _) {
          if (dashboardProvider.current == null) {
            return const Center(
              child: CircularProgressIndicator(color: AppColors.accent),
            );
          }

          final pumpOn = pumpProvider.pumpOn;
          final mode = pumpProvider.mode;

          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildCurrentStatus(pumpOn),
                const SizedBox(height: 20),
                if (pumpProvider.isManualOverride)
                  OverrideTimer(
                    remainingSeconds: pumpProvider.remainingSeconds,
                    totalSeconds: 30 * 60,
                    onExpired: () => pumpProvider.resumeAuto(),
                  ),
                const SizedBox(height: 16),
                PumpToggle(
                  isPumpOn: pumpOn,
                  loading: pumpProvider.loading,
                  onCommand: (type) => pumpProvider.sendCommand(type),
                ),
                const SizedBox(height: 20),
                AutoControlStatus(
                  mode: mode,
                  autoOffLevel: 95,
                  remainingMinutes: pumpProvider.remainingMinutes,
                ),
                const SizedBox(height: 20),
                CommandLog(commands: pumpProvider.commandLog),
                if (pumpProvider.error != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.danger.withAlpha(26),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline, color: AppColors.danger),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            pumpProvider.error!,
                            style: const TextStyle(color: AppColors.danger),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCurrentStatus(bool isOn) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: isOn
                  ? AppColors.accent.withAlpha(26)
                  : AppColors.textSecondary.withAlpha(26),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.water_drop,
              color: isOn ? AppColors.accent : AppColors.textSecondary,
              size: 32,
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'CURRENT STATUS',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: isOn ? AppColors.accent : AppColors.textSecondary,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      isOn ? 'RUNNING' : 'OFF',
                      style: TextStyle(
                        color: isOn ? AppColors.accent : AppColors.textSecondary,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}