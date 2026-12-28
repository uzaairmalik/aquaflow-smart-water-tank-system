import 'package:flutter/material.dart';
import '../../config/theme_config.dart';

class ModelInfoFooter extends StatelessWidget {
  final String modelVersion;
  final double accuracy;
  final DateTime lastTrained;

  const ModelInfoFooter({
    super.key,
    required this.modelVersion,
    required this.accuracy,
    required this.lastTrained,
  });

  String get _timeAgo {
    final diff = DateTime.now().difference(lastTrained);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface.withAlpha(128),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _infoItem('Model', modelVersion),
          Container(
            width: 1,
            height: 24,
            color: AppColors.textSecondary.withAlpha(51),
          ),
          _infoItem('MAE', '~$accuracy hrs'),
          Container(
            width: 1,
            height: 24,
            color: AppColors.textSecondary.withAlpha(51),
          ),
          _infoItem('Last trained', _timeAgo),
        ],
      ),
    );
  }

  Widget _infoItem(String label, String value) {
    return Column(
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 10,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}