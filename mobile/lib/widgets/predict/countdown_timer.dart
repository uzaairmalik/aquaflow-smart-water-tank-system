import 'dart:async';
import 'package:flutter/material.dart';
import '../../config/theme_config.dart';

class CountdownTimer extends StatefulWidget {
  final Duration duration;
  final bool isUrgent;

  const CountdownTimer({
    super.key,
    required this.duration,
    this.isUrgent = false,
  });

  @override
  State<CountdownTimer> createState() => _CountdownTimerState();
}

class _CountdownTimerState extends State<CountdownTimer> {
  late Duration _remaining;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _remaining = widget.duration;
    _startTimer();
  }

  void _startTimer() {
    _timer = Timer.periodic(const Duration(minutes: 1), (timer) {
      if (mounted) {
        setState(() {
          if (_remaining.inMinutes > 0) {
            _remaining = _remaining - const Duration(minutes: 1);
          } else {
            timer.cancel();
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String get _formatted {
    final hours = _remaining.inHours;
    final minutes = _remaining.inMinutes % 60;
    return '${hours}h ${minutes}m';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: widget.isUrgent
            ? AppColors.danger.withAlpha(26)
            : AppColors.surface,
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
        border: Border.all(
          color: widget.isUrgent ? AppColors.danger : Colors.transparent,
          width: 2,
        ),
      ),
      child: Column(
        children: [
          Icon(
            widget.isUrgent ? Icons.warning_amber : Icons.timer,
            size: 48,
            color: widget.isUrgent ? AppColors.danger : AppColors.accent,
          ),
          const SizedBox(height: 16),
          Text(
            _formatted,
            style: TextStyle(
              fontSize: 48,
              fontWeight: FontWeight.bold,
              color: widget.isUrgent ? AppColors.danger : AppColors.accent,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Estimated time until empty',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }
}