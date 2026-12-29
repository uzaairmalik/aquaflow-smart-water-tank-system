// lib/widgets/loading_shimmer.dart
// Animated shimmer placeholder with Warm Porcelain tones.

import 'package:flutter/material.dart';
import '../config/theme_config.dart';

class LoadingShimmer extends StatefulWidget {
  final double height;
  final double borderRadius;
  final EdgeInsets? margin;

  const LoadingShimmer({
    super.key,
    this.height = 120,
    this.borderRadius = 16,
    this.margin,
  });

  @override
  State<LoadingShimmer> createState() => _LoadingShimmerState();
}

class _LoadingShimmerState extends State<LoadingShimmer>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
    _animation = Tween<double>(begin: -1.0, end: 2.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: widget.height,
      margin: widget.margin,
      child: AnimatedBuilder(
        animation: _animation,
        builder: (_, __) {
          return Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              border: Border.all(
                color: AquaFlowColors.borderSubtle,
                width: 1,
              ),
              gradient: LinearGradient(
                begin: Alignment(_animation.value - 1, 0),
                end: Alignment(_animation.value, 0),
                colors: const [
                  AquaFlowColors.surfaceContainerLow,
                  AquaFlowColors.surfaceContainerLowest,
                  AquaFlowColors.surfaceContainerLow,
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
