import 'dart:async';
import 'package:flutter/material.dart';
import '../../config/theme_config.dart';

class OverrideTimer extends StatefulWidget {
  final int remainingSeconds;
  final int totalSeconds;
  final VoidCallback? onExpired;

  const OverrideTimer({
    super.key,
    required this.remainingSeconds,
    required this.totalSeconds,
    this.onExpired,
  });

  @override
  State<OverrideTimer> createState() => _OverrideTimerState();
}

class _OverrideTimerState extends State<OverrideTimer> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _startTimer() {
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (widget.remainingSeconds <= 0) {
        timer.cancel();
        widget.onExpired?.call();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String get _formatted {
    final minutes = widget.remainingSeconds ~/ 60;
    final seconds = widget.remainingSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  double get _progress {
    if (widget.totalSeconds == 0) return 0;
    return widget.remainingSeconds / widget.totalSeconds;
  }

  @override
  Widget build(BuildContext context) {
    final isLow = widget.remainingSeconds < 60;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isLow
            ? AppColors.danger.withAlpha(26)
            : AppColors.surface,
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
        border: isLow
            ? Border.all(color: AppColors.danger, width: 2)
            : null,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 50,
            height: 50,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: _progress,
                  strokeWidth: 4,
                  backgroundColor: AppColors.textSecondary.withAlpha(51),
                  valueColor: AlwaysStoppedAnimation(
                    isLow ? AppColors.danger : AppColors.accent,
                  ),
                ),
                const Icon(
                  Icons.timer,
                  color: AppColors.textSecondary,
                  size: 20,
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'MANUAL OVERRIDE ACTIVE',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _formatted,
                  style: TextStyle(
                    color: isLow ? AppColors.danger : AppColors.textPrimary,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace',
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isLow ? 'Expiring soon!' : 'Auto-resume when expired',
                  style: TextStyle(
                    color: isLow ? AppColors.danger : AppColors.textSecondary,
                    fontSize: 11,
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