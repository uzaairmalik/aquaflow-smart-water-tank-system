// lib/screens/water_quality/water_quality_screen.dart
// AquaFlow Water Quality Telemetry (Stitch UI 2.0 Warm Porcelain)

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme_config.dart';
import '../../config/app_constants.dart';
import '../../providers/quality_provider.dart';
import '../../providers/control_provider.dart';
import '../../widgets/loading_shimmer.dart';
import '../../widgets/aquaflow_background.dart';
import '../../widgets/aquaflow_header.dart';
import '../../utils/provider_utils.dart';

class WaterQualityScreen extends StatefulWidget {
  const WaterQualityScreen({super.key});

  @override
  State<WaterQualityScreen> createState() => _WaterQualityScreenState();
}

class _WaterQualityScreenState extends State<WaterQualityScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<QualityProvider>().startAutoRefresh();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<QualityProvider>();

    return Scaffold(
      backgroundColor: AquaFlowColors.background,
      appBar: const AquaFlowHeader(section: 'QUALITY'),
      body: AquaFlowBackground(
        child: provider.isLoading && provider.tdsChartData.isEmpty
            ? _buildLoadingState()
            : RefreshIndicator(
                onRefresh: () {
                  HapticFeedback.lightImpact();
                  return provider.fetchQualityData();
                },
                color: AquaFlowColors.primaryContainer,
                backgroundColor: AquaFlowColors.surfaceCard,
                child: _buildContent(provider),
              ),
      ),
    );
  }

  Widget _buildLoadingState() {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: const [
          LoadingShimmer(height: 110, borderRadius: 22),
          SizedBox(height: 16),
          LoadingShimmer(height: 190, borderRadius: 22),
          SizedBox(height: 16),
          LoadingShimmer(height: 190, borderRadius: 22),
          SizedBox(height: 16),
          LoadingShimmer(height: 190, borderRadius: 22),
        ],
      ),
    );
  }

  Widget _buildContent(QualityProvider provider) {
    final latest = provider.latestReading;
    final score = latest?.qualityScore ?? 92;
    final tdsPpm = latest?.tdsPpm ?? 245.0;
    final turbidityNtu = latest?.turbidityNtu ?? 1.2;

    final control = maybeWatch<ControlProvider>(context);
    final deviceStatus = control?.deviceStatus ?? DeviceOnlineStatus.checking;
    final lastSeen = control?.lastSeenText ?? '';
    final isLive = deviceStatus == DeviceOnlineStatus.online;
    final statusColor = isLive
        ? AquaFlowColors.secondary
        : (deviceStatus == DeviceOnlineStatus.offline
            ? AquaFlowColors.warningOrange
            : AquaFlowColors.outline);
    final statusText = isLive
        ? 'Live sensor monitoring'
        : (deviceStatus == DeviceOnlineStatus.offline
            ? 'Sensor offline · $lastSeen'
            : 'Checking sensor link...');

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(left: 20, right: 20, top: 16, bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Sub-bar Header Context
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Water Quality',
                      style: GoogleFonts.bricolageGrotesque(
                        color: AquaFlowColors.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            statusText,
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textSecondary,
                              fontSize: 12,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Refresh quality data',
                icon: const Icon(Icons.refresh, color: AquaFlowColors.textSecondary, size: 22),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  provider.fetchQualityData();
                },
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Error Alert if present
          if (provider.errorMessage != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AquaFlowColors.warningOrangeTint,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AquaFlowColors.warningOrange.withValues(alpha: 0.3),
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: AquaFlowColors.warningOrange, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      provider.errorMessage!,
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFF8A5A00),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Safety Status Banner Card (Dynamic based on sensor thresholds)
          _buildSafetyBanner(tdsPpm, turbidityNtu),
          const SizedBox(height: 16),

          // Telemetry Bento Grid
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Left: Overall Index Circular Gauge
              Expanded(
                child: Container(
                  height: 195,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  decoration: BoxDecoration(
                    color: AquaFlowColors.surfaceCard,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
                    boxShadow: const [
                      BoxShadow(color: Color(0x060F1D23), blurRadius: 8, offset: Offset(0, 2)),
                    ],
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              'OVERALL INDEX',
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.dmSans(
                                color: AquaFlowColors.textSecondary,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AquaFlowConstants.getQualityScoreColor(score).withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(9999),
                            ),
                            child: Text(
                              score >= 80 ? 'EXCELLENT' : (score >= 60 ? 'FAIR' : 'POOR'),
                              style: GoogleFonts.dmSans(
                                color: AquaFlowConstants.getQualityScoreColor(score),
                                fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.2,
                              ),
                            ),
                          ),
                        ],
                      ),
                      // Metric Score Display (Clean typography, no overlapping circle)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  '$score',
                                  style: GoogleFonts.bricolageGrotesque(
                                    color: AquaFlowColors.textPrimary,
                                    fontSize: 44,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -1.0,
                                    height: 1.0,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '/100',
                                  style: GoogleFonts.dmSans(
                                    color: AquaFlowColors.textMuted,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Purity Index',
                              style: GoogleFonts.dmSans(
                                color: AquaFlowColors.textSecondary,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: AquaFlowConstants.getQualityScoreColor(score),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Water Quality Index',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowConstants.getQualityScoreColor(score),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),

              // Right Stack: TDS Value + Water Clarity
              Expanded(
                child: SizedBox(
                  height: 195,
                  child: Column(
                    children: [
                      // TDS Tile
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            color: AquaFlowColors.surfaceCard,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
                            boxShadow: const [
                              BoxShadow(color: Color(0x060F1D23), blurRadius: 6, offset: Offset(0, 2)),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Text(
                                      'TDS VALUE',
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.dmSans(
                                        color: AquaFlowColors.textSecondary,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: AquaFlowConstants.getTdsColor(tdsPpm).withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(9999),
                                    ),
                                    child: Text(
                                      AquaFlowConstants.getTdsLabel(tdsPpm).toUpperCase(),
                                      style: GoogleFonts.dmSans(
                                        color: AquaFlowConstants.getTdsColor(tdsPpm),
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    tdsPpm.toStringAsFixed(0),
                                    style: GoogleFonts.bricolageGrotesque(
                                      color: AquaFlowColors.textPrimary,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'ppm',
                                    style: GoogleFonts.dmSans(
                                      color: AquaFlowColors.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                AquaFlowConstants.getTdsLabel(tdsPpm),
                                style: GoogleFonts.dmSans(
                                  color: AquaFlowConstants.getTdsColor(tdsPpm),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Clarity Tile
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            color: AquaFlowColors.surfaceCard,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
                            boxShadow: const [
                              BoxShadow(color: Color(0x060F1D23), blurRadius: 6, offset: Offset(0, 2)),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Text(
                                      'CLARITY',
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.dmSans(
                                        color: AquaFlowColors.textSecondary,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: AquaFlowConstants.getTurbidityColor(turbidityNtu).withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(9999),
                                    ),
                                    child: Text(
                                      turbidityNtu < AquaFlowConstants.turbidityClear
                                          ? 'CRYSTAL'
                                          : (turbidityNtu < AquaFlowConstants.turbidityOk
                                              ? 'CLEAR'
                                              : (turbidityNtu < AquaFlowConstants.turbidityAlert ? 'CLOUDY' : 'TURBID')),
                                      style: GoogleFonts.dmSans(
                                        color: AquaFlowConstants.getTurbidityColor(turbidityNtu),
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    turbidityNtu.toStringAsFixed(1),
                                    style: GoogleFonts.bricolageGrotesque(
                                      color: AquaFlowColors.textPrimary,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'NTU',
                                    style: GoogleFonts.dmSans(
                                      color: AquaFlowColors.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                AquaFlowConstants.getTurbidityLabel(turbidityNtu),
                                style: GoogleFonts.dmSans(
                                  color: AquaFlowConstants.getTurbidityColor(turbidityNtu),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // TDS Trend (24h) Chart Card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AquaFlowColors.surfaceCard,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
              boxShadow: const [
                BoxShadow(color: Color(0x060F1D23), blurRadius: 8, offset: Offset(0, 2)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: AquaFlowColors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.ssid_chart, color: AquaFlowColors.primaryContainer, size: 18),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'TDS Trend (24h)',
                                  style: GoogleFonts.bricolageGrotesque(
                                    color: AquaFlowColors.textPrimary,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  'Last 24 hours trend',
                                  style: GoogleFonts.dmSans(
                                    color: AquaFlowColors.textMuted,
                                    fontSize: 11,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AquaFlowColors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(9999),
                      ),
                      child: Text(
                        'Current: ${tdsPpm.toStringAsFixed(0)} ppm',
                        style: GoogleFonts.dmSans(
                          color: AquaFlowColors.textSecondary,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 140,
                  child: _buildTdsChart(provider.tdsChartData),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Clarity Trend (24h) Chart Card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AquaFlowColors.surfaceCard,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
              boxShadow: const [
                BoxShadow(color: Color(0x060F1D23), blurRadius: 8, offset: Offset(0, 2)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: AquaFlowColors.secondaryContainer.withValues(alpha: 0.4),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.opacity, color: AquaFlowColors.secondary, size: 18),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Clarity Trend (24h)',
                                  style: GoogleFonts.bricolageGrotesque(
                                    color: AquaFlowColors.textPrimary,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  'Last 24 hours trend',
                                  style: GoogleFonts.dmSans(
                                    color: AquaFlowColors.textMuted,
                                    fontSize: 11,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AquaFlowColors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(9999),
                      ),
                      child: Text(
                        'Current: ${turbidityNtu.toStringAsFixed(1)} NTU',
                        style: GoogleFonts.dmSans(
                          color: AquaFlowColors.textSecondary,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 140,
                  child: _buildTurbidityChart(provider.turbidityChartData),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Educational Insight Card: What is TDS?
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AquaFlowColors.surfaceCard,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
              boxShadow: const [
                BoxShadow(color: Color(0x060F1D23), blurRadius: 8, offset: Offset(0, 2)),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: const BoxDecoration(
                    color: AquaFlowColors.primaryFixed,
                    shape: BoxShape.circle,
                  ),
                  child: const Center(
                    child: Icon(Icons.info_outline, color: AquaFlowColors.primary, size: 20),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'What is TDS?',
                        style: GoogleFonts.bricolageGrotesque(
                          color: AquaFlowColors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Total Dissolved Solids refers to inorganic salts and organic matter in solution. WHO guidelines recommend TDS levels below 500 ppm for optimal drinking water safety.',
                        style: GoogleFonts.dmSans(
                          color: AquaFlowColors.textSecondary,
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildSafetyBanner(double tdsPpm, double turbidityNtu) {
    final isSafe = AquaFlowConstants.isWaterSafe(tdsPpm, turbidityNtu);
    final isWarning = AquaFlowConstants.isWaterWarning(tdsPpm, turbidityNtu);

    final Color bgColor = isSafe
        ? AquaFlowColors.secondaryContainer.withValues(alpha: 0.45)
        : isWarning
            ? AquaFlowColors.warningOrangeTint
            : AquaFlowColors.errorContainer;

    final Color iconBg = isSafe
        ? AquaFlowColors.secondary
        : isWarning
            ? AquaFlowColors.warningOrange
            : AquaFlowColors.error;

    final IconData iconData = isSafe
        ? Icons.verified
        : isWarning
            ? Icons.warning_rounded
            : Icons.gpp_bad_rounded;

    final String title = isSafe
        ? 'Safe for drinking & washing'
        : isWarning
            ? 'Water Quality Warning'
            : 'Water is Unsafe';

    final String desc = isSafe
        ? 'Your water quality is performing optimally. TDS and turbidity are well within standard WHO biological tolerances.'
        : isWarning
            ? 'Elevated TDS or turbidity detected. Consider inspecting and cleaning the tank or its inlet filter.'
            : 'Critical levels detected. Avoid drinking this water until readings return to the safe range.';

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: iconBg.withValues(alpha: 0.25),
          width: 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: iconBg,
              shape: BoxShape.circle,
            ),
            child: Icon(iconData, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.bricolageGrotesque(
                    color: AquaFlowColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  desc,
                  style: GoogleFonts.dmSans(
                    color: AquaFlowColors.textSecondary,
                    fontSize: 13,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Trend charts ──────────────────────────────────────────────────────────
  // Points keep the original even spacing across the chart width, but the
  // x-axis now shows the real bucket times (first / middle / latest) instead
  // of fixed "00:00 … NOW" labels, and the y-axis grows when readings exceed
  // the default scale instead of clipping them off the top of the card.

  List<FlSpot> _convertToSpots(List<ChartDataPoint> data) {
    if (data.isEmpty) return const [];
    if (data.length == 1) {
      // A single bucket would render as an invisible zero-length line.
      return [FlSpot(0, data.first.value), FlSpot(24, data.first.value)];
    }
    return data.asMap().entries.map((e) {
      final x = (e.key / (data.length - 1)) * 24.0;
      return FlSpot(x, e.value.value);
    }).toList();
  }

  ChartDataPoint? _pointAtX(List<ChartDataPoint> data, double x) {
    if (data.isEmpty) return null;
    if (data.length == 1) return data.first;
    final idx = ((x / 24.0) * (data.length - 1)).round().clamp(0, data.length - 1);
    return data[idx];
  }

  static double _niceMax(double observedMax, double floor, double step) {
    final target = observedMax * 1.15;
    if (target <= floor) return floor;
    return (target / step).ceil() * step;
  }

  Widget _buildEmptyChart(String message) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.show_chart_rounded, color: AquaFlowColors.outlineVariant, size: 28),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildTrendChart({
    required List<ChartDataPoint> data,
    required Color color,
    required double threshold,
    required String thresholdLabel,
    required double defaultMax,
    required double maxStep,
    required double defaultInterval,
    required String unit,
    required int decimals,
    required double reservedLeft,
  }) {
    if (data.isEmpty) {
      return _buildEmptyChart('No readings in the last 24 hours');
    }

    final spots = _convertToSpots(data);
    final observedMax = data.map((d) => d.value).reduce((a, b) => a > b ? a : b);
    final maxY = _niceMax(observedMax, defaultMax, maxStep);
    final interval = maxY <= defaultMax
        ? defaultInterval
        : ((maxY / 3) / maxStep).ceil() * maxStep;
    final timeFmt = DateFormat('HH:mm');
    final labelStyle = GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 10);

    return LineChart(
      LineChartData(
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: interval,
          getDrawingHorizontalLine: (value) => FlLine(
            color: AquaFlowColors.borderSubtle,
            strokeWidth: 1,
            dashArray: [4, 4],
          ),
        ),
        titlesData: FlTitlesData(
          show: true,
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: reservedLeft,
              interval: interval,
              getTitlesWidget: (value, meta) {
                // fl_chart also asks for a label at maxY; skip it unless it is a
                // real interval step, otherwise it overlaps the one below.
                final isStep = (value / interval - (value / interval).round()).abs() < 0.001;
                if (value > maxY || !isStep) return const SizedBox.shrink();
                return Text('${value.toInt()}', style: labelStyle);
              },
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: 12,
              getTitlesWidget: (value, meta) {
                final v = value.round();
                if (v != 0 && v != 12 && v != 24) return const SizedBox.shrink();
                if (v == 12 && data.length < 3) return const SizedBox.shrink();
                if (v == 24) {
                  return Text(
                    'Latest',
                    style: GoogleFonts.dmSans(color: color, fontSize: 10, fontWeight: FontWeight.w700),
                  );
                }
                final point = _pointAtX(data, value);
                if (point == null) return const SizedBox.shrink();
                return Text(timeFmt.format(point.time), style: labelStyle);
              },
            ),
          ),
        ),
        borderData: FlBorderData(show: false),
        minX: 0,
        maxX: 24,
        minY: 0,
        maxY: maxY,
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => AquaFlowColors.textPrimary,
            tooltipBorderRadius: BorderRadius.circular(10),
            getTooltipItems: (touched) => touched.map((t) {
              final point = _pointAtX(data, t.x);
              final time = point != null ? timeFmt.format(point.time) : '';
              return LineTooltipItem(
                '${t.y.toStringAsFixed(decimals)} $unit\n',
                GoogleFonts.dmSans(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                children: [
                  TextSpan(
                    text: time,
                    style: GoogleFonts.dmSans(color: Colors.white70, fontSize: 10),
                  ),
                ],
              );
            }).toList(),
          ),
        ),
        extraLinesData: ExtraLinesData(
          horizontalLines: [
            HorizontalLine(
              y: threshold,
              color: AquaFlowColors.dangerRed.withValues(alpha: 0.8),
              strokeWidth: 1.2,
              dashArray: [4, 4],
              label: HorizontalLineLabel(
                show: true,
                alignment: Alignment.topRight,
                style: GoogleFonts.dmSans(
                  color: AquaFlowColors.dangerRed,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                ),
                labelResolver: (_) => thresholdLabel,
              ),
            ),
          ],
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            preventCurveOverShooting: true,
            color: color,
            barWidth: 2.5,
            isStrokeCapRound: true,
            dotData: const FlDotData(show: false),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  color.withValues(alpha: 0.25),
                  color.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTdsChart(List<ChartDataPoint> data) {
    return _buildTrendChart(
      data: data,
      color: AquaFlowColors.chartTds,
      threshold: AquaFlowConstants.tdsAlertThreshold,
      thresholdLabel: 'Limit ${AquaFlowConstants.tdsAlertThreshold.toInt()}',
      defaultMax: 700,
      maxStep: 100,
      defaultInterval: 300,
      unit: 'ppm',
      decimals: 0,
      reservedLeft: 34,
    );
  }

  Widget _buildTurbidityChart(List<ChartDataPoint> data) {
    return _buildTrendChart(
      data: data,
      color: AquaFlowColors.chartTurbidity,
      threshold: AquaFlowConstants.turbidityAlert,
      thresholdLabel: 'Limit ${AquaFlowConstants.turbidityAlert.toInt()}',
      defaultMax: 20,
      maxStep: 5,
      defaultInterval: 10,
      unit: 'NTU',
      decimals: 1,
      reservedLeft: 28,
    );
  }
}
