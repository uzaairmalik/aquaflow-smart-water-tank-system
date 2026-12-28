import 'package:flutter/material.dart';
import 'package:percent_indicator/circular_percent_indicator.dart';
import '../../config/theme_config.dart';

class WaterGauge extends StatelessWidget {
  final double percentage;
  final Duration animationDuration;

  const WaterGauge({
    super.key,
    required this.percentage,
    this.animationDuration = const Duration(milliseconds: 800),
  });

  Color get _color {
    if (percentage <= 20) return AppColors.danger;
    if (percentage <= 40) return AppColors.warning;
    if (percentage <= 70) return const Color(0xFFFFC107);
    return AppColors.accent;
  }

  String get _statusText {
    if (percentage <= 20) return 'CRITICAL';
    if (percentage <= 40) return 'LOW';
    if (percentage <= 70) return 'NORMAL';
    return 'FULL';
  }

  @override
  Widget build(BuildContext context) {
    return CircularPercentIndicator(
      radius: 100,
      lineWidth: AppDimensions.gaugeStrokeWidth,
      percent: (percentage / 100).clamp(0.0, 1.0),
      center: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '${percentage.round()}%',
            style: const TextStyle(
              fontSize: 36,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _statusText,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: _color,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Water Level',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
      progressColor: _color,
      backgroundColor: AppColors.surface,
      circularStrokeCap: CircularStrokeCap.round,
      animation: true,
      animationDuration: animationDuration.inMilliseconds,
    );
  }
}

class MiniWaterGauge extends StatelessWidget {
  final double percentage;
  final bool compact;

  const MiniWaterGauge({
    super.key,
    required this.percentage,
    this.compact = false,
  });

  Color get _color {
    if (percentage <= 20) return AppColors.danger;
    if (percentage <= 40) return AppColors.warning;
    return AppColors.accent;
  }

  @override
  Widget build(BuildContext context) {
    return CircularPercentIndicator(
      radius: compact ? 30 : 40,
      lineWidth: compact ? 6 : 8,
      percent: (percentage / 100).clamp(0.0, 1.0),
      center: Text(
        '${percentage.round()}%',
        style: TextStyle(
          fontSize: compact ? 10 : 12,
          fontWeight: FontWeight.bold,
          color: AppColors.textPrimary,
        ),
      ),
      progressColor: _color,
      backgroundColor: AppColors.surface,
      circularStrokeCap: CircularStrokeCap.round,
      animation: true,
    );
  }
}