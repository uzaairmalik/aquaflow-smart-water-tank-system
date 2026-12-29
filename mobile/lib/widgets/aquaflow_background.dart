// lib/widgets/aquaflow_background.dart
// Warm Porcelain background wrapper matching Stitch UI 2.0.

import 'package:flutter/material.dart';
import '../config/theme_config.dart';

class AquaFlowBackground extends StatelessWidget {
  final Widget child;

  const AquaFlowBackground({
    super.key,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: const BoxDecoration(
        color: AquaFlowColors.background,
      ),
      child: child,
    );
  }
}
