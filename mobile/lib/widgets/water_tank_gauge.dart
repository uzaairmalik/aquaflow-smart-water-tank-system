// lib/widgets/water_tank_gauge.dart
// Circular Physical Reservoir Gauge (Stitch UI 2.0 Warm Porcelain)

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'dart:math' as math;
import '../config/theme_config.dart';
import '../config/app_constants.dart';

class WaterTankGauge extends StatefulWidget {
  final double percentage; // 0.0 to 100.0
  final double size;

  const WaterTankGauge({
    super.key,
    required this.percentage,
    this.size = 220,
  });

  @override
  State<WaterTankGauge> createState() => _WaterTankGaugeState();
}

class _WaterTankGaugeState extends State<WaterTankGauge>
    with TickerProviderStateMixin {
  late AnimationController _levelController;
  late AnimationController _waveController;
  late Animation<double> _levelAnimation;
  double _oldPercentage = 0;

  @override
  void initState() {
    super.initState();
    _levelController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    _levelAnimation = Tween<double>(begin: 0, end: widget.percentage).animate(
      CurvedAnimation(parent: _levelController, curve: Curves.easeOutCubic),
    );
    _levelController.forward();

    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat();
  }

  @override
  void didUpdateWidget(WaterTankGauge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.percentage != widget.percentage) {
      _oldPercentage = oldWidget.percentage;
      _levelAnimation = Tween<double>(
        begin: _oldPercentage,
        end: widget.percentage,
      ).animate(CurvedAnimation(parent: _levelController, curve: Curves.easeOutCubic));
      _levelController
        ..reset()
        ..forward();
    }
  }

  @override
  void dispose() {
    _levelController.dispose();
    _waveController.dispose();
    super.dispose();
  }

  Color _getFluidPrimary(double pct) {
    if (pct < AquaFlowConstants.pumpAutoOnLevel) return AquaFlowColors.dangerRed;
    if (pct >= AquaFlowConstants.pumpAutoOffLevel) return AquaFlowColors.safeGreen;
    return AquaFlowColors.primaryContainer; // #3F97D8
  }

  Color _getFluidSecondary(double pct) {
    if (pct < AquaFlowConstants.pumpAutoOnLevel) return const Color(0xFFFAE3E1);
    if (pct >= AquaFlowConstants.pumpAutoOffLevel) return const Color(0xFFDFF2E8);
    return AquaFlowColors.primaryFixedDim; // #94CCFF
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_levelAnimation, _waveController]),
      builder: (context, _) {
        final currentLevel = _levelAnimation.value.clamp(0.0, 100.0);
        final wavePhase = _waveController.value * 2 * math.pi;
        final fluidColor = _getFluidPrimary(currentLevel);
        final meniscusColor = _getFluidSecondary(currentLevel);

        return Semantics(
          label:
              'Tank water level ${widget.percentage.clamp(0.0, 100.0).toStringAsFixed(0)} percent',
          excludeSemantics: true,
          child: Container(
          width: widget.size,
          height: widget.size,
          padding: const EdgeInsets.all(8.0),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AquaFlowColors.surfaceContainerLow, // #E7F6FE
            border: Border.all(
              color: AquaFlowColors.borderSubtle,
              width: 1.0,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A0F1D23),
                blurRadius: 10,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Container(
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: AquaFlowColors.surfaceContainerLowest, // #FFFFFF
            ),
            child: ClipOval(
              child: Stack(
                children: [
                  // Fluid Fill and Wave Painter
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _TactileWavePainter(
                        percentage: currentLevel,
                        phase: wavePhase,
                        frontColor: fluidColor,
                        meniscusColor: meniscusColor,
                      ),
                    ),
                  ),
                  // Center Readout Slab
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${currentLevel.toStringAsFixed(0)}%',
                          style: GoogleFonts.bricolageGrotesque(
                            color: AquaFlowColors.textPrimary,
                            fontSize: 44,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -1.0,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            // Soft halo keeps the readout legible where the
                            // animated wave crosses behind the digits.
                            shadows: const [
                              Shadow(color: Color(0xCCFFFFFF), blurRadius: 12),
                            ],
                          ),
                        ),
                        Text(
                          'CAPACITY',
                          style: GoogleFonts.dmSans(
                            color: AquaFlowColors.textSecondary,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                            shadows: const [
                              Shadow(color: Color(0xCCFFFFFF), blurRadius: 8),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        );
      },
    );
  }
}

class _TactileWavePainter extends CustomPainter {
  final double percentage;
  final double phase;
  final Color frontColor;
  final Color meniscusColor;

  _TactileWavePainter({
    required this.percentage,
    required this.phase,
    required this.frontColor,
    required this.meniscusColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (percentage <= 0) return;

    final baseHeight = size.height * (1.0 - (percentage / 100.0));
    final waveAmplitude = percentage > 98 ? 1.5 : 4.5;
    final waveLength = size.width;

    // 1. Draw Meniscus Wave (Secondary top edge highlight)
    final meniscusPaint = Paint()
      ..color = meniscusColor
      ..style = PaintingStyle.fill;

    final meniscusPath = Path();
    meniscusPath.moveTo(0, size.height);
    meniscusPath.lineTo(0, baseHeight);

    for (double x = 0; x <= size.width; x += 1) {
      final y = baseHeight +
          math.sin((x / waveLength) * 2 * math.pi + phase + 0.8) *
              waveAmplitude - 3.0;
      meniscusPath.lineTo(x, y);
    }
    meniscusPath.lineTo(size.width, size.height);
    meniscusPath.close();
    canvas.drawPath(meniscusPath, meniscusPaint);

    // 2. Draw Main Fluid Fill (Front wave)
    final frontPaint = Paint()
      ..color = frontColor
      ..style = PaintingStyle.fill;

    final frontPath = Path();
    frontPath.moveTo(0, size.height);
    frontPath.lineTo(0, baseHeight);

    for (double x = 0; x <= size.width; x += 1) {
      final y = baseHeight +
          math.sin((x / waveLength) * 2 * math.pi + phase) * waveAmplitude;
      frontPath.lineTo(x, y);
    }
    frontPath.lineTo(size.width, size.height);
    frontPath.close();
    canvas.drawPath(frontPath, frontPaint);
  }

  @override
  bool shouldRepaint(covariant _TactileWavePainter oldDelegate) {
    return oldDelegate.percentage != percentage ||
        oldDelegate.phase != phase ||
        oldDelegate.frontColor != frontColor ||
        oldDelegate.meniscusColor != meniscusColor;
  }
}
