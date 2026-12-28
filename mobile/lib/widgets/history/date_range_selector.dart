import 'package:flutter/material.dart';
import '../../config/theme_config.dart';

enum DateRangeOption { week, month, custom }

class DateRangeSelector extends StatelessWidget {
  final DateRangeOption selected;
  final Function(DateRangeOption) onChanged;

  const DateRangeSelector({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildOption(DateRangeOption.week, '7 Days'),
          _buildOption(DateRangeOption.month, '30 Days'),
        ],
      ),
    );
  }

  Widget _buildOption(DateRangeOption option, String label) {
    final isSelected = selected == option;
    return GestureDetector(
      onTap: () => onChanged(option),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.accent : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? AppColors.primary : AppColors.textSecondary,
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}