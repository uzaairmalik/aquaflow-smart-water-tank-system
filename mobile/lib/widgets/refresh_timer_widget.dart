import 'dart:async';
import 'package:flutter/material.dart';
import '../config/theme_config.dart';
import '../utils/formatters.dart';

class RefreshTimerWidget extends StatefulWidget {
  final DateTime? lastUpdated;
  final VoidCallback? onRefreshPressed;

  const RefreshTimerWidget({
    super.key,
    this.lastUpdated,
    this.onRefreshPressed,
  });

  @override
  State<RefreshTimerWidget> createState() => _RefreshTimerWidgetState();
}

class _RefreshTimerWidgetState extends State<RefreshTimerWidget> {
  Timer? _timer;
  int _secondsAgo = 0;

  @override
  void initState() {
    super.initState();
    _startTimer();
    _updateSeconds();
  }

  void _startTimer() {
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        _updateSeconds();
      }
    });
  }

  void _updateSeconds() {
    if (widget.lastUpdated != null) {
      setState(() {
        _secondsAgo = DateTime.now().difference(widget.lastUpdated!).inSeconds;
      });
    }
  }

  @override
  void didUpdateWidget(RefreshTimerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.lastUpdated != oldWidget.lastUpdated) {
      _updateSeconds();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.lastUpdated == null
        ? 'Connecting...'
        : 'Last synced ${formatAge(Duration(seconds: _secondsAgo))}';

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AquaFlowColors.textMuted,
              fontSize: 12,
              fontWeight: FontWeight.w400,
            ),
          ),
        ),
        if (widget.onRefreshPressed != null) ...[
          IconButton(
            tooltip: 'Refresh now',
            visualDensity: VisualDensity.compact,
            onPressed: widget.onRefreshPressed,
            icon: const Icon(
              Icons.refresh,
              color: AquaFlowColors.textSecondary,
              size: 20,
            ),
          ),
        ],
      ],
    );
  }
}
