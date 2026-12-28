import 'package:flutter/material.dart';
import '../../config/theme_config.dart';
import '../../models/pump_command.dart';

class AutoControlStatus extends StatelessWidget {
  final PumpMode mode;
  final double? autoOffLevel;
  final int remainingMinutes;

  const AutoControlStatus({
    super.key,
    required this.mode,
    this.autoOffLevel,
    required this.remainingMinutes,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: _getModeColor.withAlpha(26),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  _getModeIcon,
                  color: _getModeColor,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'CONTROL MODE',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _getModeLabel,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (mode != PumpMode.auto) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.warning.withAlpha(26),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.timer,
                    color: AppColors.warning,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Manual override expires in $remainingMinutes min',
                    style: const TextStyle(
                      color: AppColors.warning,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (mode == PumpMode.auto && autoOffLevel != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(
                  Icons.settings_backup_restore,
                  color: AppColors.textSecondary,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Text(
                  'Auto-OFF at $autoOffLevel% level',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Color get _getModeColor {
    switch (mode) {
      case PumpMode.auto:
        return AppColors.accent;
      case PumpMode.manualOn:
        return AppColors.warning;
      case PumpMode.manualOff:
        return AppColors.danger;
    }
  }

  IconData get _getModeIcon {
    switch (mode) {
      case PumpMode.auto:
        return Icons.autorenew;
      case PumpMode.manualOn:
        return Icons.power;
      case PumpMode.manualOff:
        return Icons.block;
    }
  }

  String get _getModeLabel {
    switch (mode) {
      case PumpMode.auto:
        return 'AUTO MODE';
      case PumpMode.manualOn:
        return 'MANUAL ON';
      case PumpMode.manualOff:
        return 'MANUAL OFF';
    }
  }
}