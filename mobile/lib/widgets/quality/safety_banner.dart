import 'package:flutter/material.dart';
import '../../config/theme_config.dart';
import '../../models/quality_assessment.dart';

class SafetyBanner extends StatelessWidget {
  final WaterQualityStatus status;

  const SafetyBanner({super.key, required this.status});

  Color get _backgroundColor {
    switch (status) {
      case WaterQualityStatus.safe:
        return AppColors.accent;
      case WaterQualityStatus.caution:
        return AppColors.warning;
      case WaterQualityStatus.unsafe:
        return AppColors.danger;
    }
  }

  String get _title {
    switch (status) {
      case WaterQualityStatus.safe:
        return 'WATER IS SAFE';
      case WaterQualityStatus.caution:
        return 'WATER CAUTION';
      case WaterQualityStatus.unsafe:
        return 'WATER UNSAFE';
    }
  }

  String get _subtitle {
    switch (status) {
      case WaterQualityStatus.safe:
        return 'Water quality is excellent. Safe for consumption.';
      case WaterQualityStatus.caution:
        return 'Check water before use. Consider filtration.';
      case WaterQualityStatus.unsafe:
        return 'Do not consume. Use alternative water source.';
    }
  }

  IconData get _icon {
    switch (status) {
      case WaterQualityStatus.safe:
        return Icons.check_circle;
      case WaterQualityStatus.caution:
        return Icons.warning;
      case WaterQualityStatus.unsafe:
        return Icons.dangerous;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            _backgroundColor,
            _backgroundColor.withAlpha(204),
          ],
        ),
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withAlpha(51),
              shape: BoxShape.circle,
            ),
            child: Icon(
              _icon,
              color: Colors.white,
              size: 28,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _subtitle,
                  style: TextStyle(
                    color: Colors.white.withAlpha(204),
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
}