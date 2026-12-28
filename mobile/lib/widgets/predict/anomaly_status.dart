import 'package:flutter/material.dart';
import '../../config/theme_config.dart';

class AnomalyStatus extends StatelessWidget {
  final bool detected;
  final String? reason;

  const AnomalyStatus({
    super.key,
    required this.detected,
    this.reason,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: detected
            ? AppColors.danger.withAlpha(26)
            : AppColors.accent.withAlpha(26),
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
        border: Border.all(
          color: detected ? AppColors.danger : AppColors.accent,
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: detected
                  ? AppColors.danger.withAlpha(51)
                  : AppColors.accent.withAlpha(51),
              shape: BoxShape.circle,
            ),
            child: Icon(
              detected ? Icons.warning : Icons.check_circle,
              color: detected ? AppColors.danger : AppColors.accent,
              size: 24,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  detected ? 'ANOMALY DETECTED' : 'NO ANOMALIES',
                  style: TextStyle(
                    color: detected ? AppColors.danger : AppColors.accent,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (detected && reason != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    reason!,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}