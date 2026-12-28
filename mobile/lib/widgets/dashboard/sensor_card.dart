import 'package:flutter/material.dart';
import '../../config/theme_config.dart';

class SensorCard extends StatelessWidget {
  final String title;
  final String value;
  final String unit;
  final String status;
  final IconData icon;
  final Color statusColor;

  const SensorCard({
    super.key,
    required this.title,
    required this.value,
    required this.unit,
    required this.status,
    required this.icon,
    required this.statusColor,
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
              Icon(
                icon,
                color: AppColors.textSecondary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 1,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                value,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  unit,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: statusColor.withAlpha(26),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              status,
              style: TextStyle(
                color: statusColor,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class TdsSensorCard extends StatelessWidget {
  final double tds;

  const TdsSensorCard({super.key, required this.tds});

  String get _status {
    if (tds <= 300) return 'EXCELLENT';
    if (tds <= 500) return 'SAFE';
    if (tds <= 800) return 'CAUTION';
    return 'UNSAFE';
  }

  Color get _color {
    if (tds <= 300) return AppColors.accent;
    if (tds <= 500) return AppColors.accent;
    if (tds <= 800) return AppColors.warning;
    return AppColors.danger;
  }

  @override
  Widget build(BuildContext context) {
    return SensorCard(
      title: 'TDS',
      value: tds.round().toString(),
      unit: 'ppm',
      status: _status,
      icon: Icons.science,
      statusColor: _color,
    );
  }
}

class TurbiditySensorCard extends StatelessWidget {
  final double turbidity;

  const TurbiditySensorCard({super.key, required this.turbidity});

  String get _status {
    if (turbidity <= 1) return 'CRYSTAL';
    if (turbidity <= 5) return 'CLEAR';
    if (turbidity <= 10) return 'HAZY';
    return 'CLOUDY';
  }

  Color get _color {
    if (turbidity <= 1) return AppColors.accent;
    if (turbidity <= 5) return AppColors.accent;
    if (turbidity <= 10) return AppColors.warning;
    return AppColors.danger;
  }

  @override
  Widget build(BuildContext context) {
    return SensorCard(
      title: 'TURBIDITY',
      value: turbidity.toStringAsFixed(1),
      unit: 'NTU',
      status: _status,
      icon: Icons.visibility,
      statusColor: _color,
    );
  }
}