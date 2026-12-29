// lib/screens/history/history_screen.dart
// AquaFlow Usage History & Telemetry Logs (Stitch UI 2.0 Warm Porcelain)

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../config/theme_config.dart';
import '../../providers/history_provider.dart';
import '../../widgets/loading_shimmer.dart';
import '../../widgets/aquaflow_background.dart';
import '../../widgets/aquaflow_header.dart';
import '../../utils/formatters.dart';
import '../../config/app_constants.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final provider = context.read<HistoryProvider>();
        if (provider.dailyData.isEmpty && !provider.isLoading) {
          provider.fetchHistory(days: 7);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<HistoryProvider>();

    return Scaffold(
      backgroundColor: AquaFlowColors.background,
      appBar: const AquaFlowHeader(section: 'HISTORY'),
      body: AquaFlowBackground(
        child: Column(
          children: [
            _buildToggleTabs(provider),
            Expanded(
              child: provider.isLoading && provider.dailyData.isEmpty
                  ? _buildLoadingState()
                  : RefreshIndicator(
                      onRefresh: () {
                        HapticFeedback.lightImpact();
                        return provider.fetchHistory(days: provider.selectedDays);
                      },
                      color: AquaFlowColors.primaryContainer,
                      backgroundColor: AquaFlowColors.surfaceCard,
                      child: _buildContent(provider),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToggleTabs(HistoryProvider provider) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Container(
        height: 48,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: AquaFlowColors.surfaceContainerHighest, // #D6E5ED
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Expanded(child: _toggleButton('7 Days', 7, provider, Icons.calendar_view_week)),
            Expanded(child: _toggleButton('30 Days', 30, provider, Icons.calendar_month)),
          ],
        ),
      ),
    );
  }

  Widget _toggleButton(String label, int days, HistoryProvider provider, IconData icon) {
    final isSelected = provider.selectedDays == days;

    return Semantics(
      button: true,
      selected: isSelected,
      label: 'Show $label',
      excludeSemantics: true,
      child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      // Tapping the period that is already shown no longer re-downloads it.
      onTap: isSelected || provider.isLoading
          ? null
          : () {
              HapticFeedback.selectionClick();
              provider.fetchHistory(days: days);
            },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected ? AquaFlowColors.surfaceCard : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: isSelected
              ? const [
                  BoxShadow(
                    color: Color(0x0A0F1D23),
                    blurRadius: 4,
                    offset: Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? AquaFlowColors.primary : AquaFlowColors.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: GoogleFonts.dmSans(
                color: isSelected ? AquaFlowColors.primary : AquaFlowColors.textSecondary,
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildLoadingState() {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: const [
          LoadingShimmer(height: 70, borderRadius: 16),
          SizedBox(height: 16),
          LoadingShimmer(height: 220, borderRadius: 22),
          SizedBox(height: 16),
          LoadingShimmer(height: 180, borderRadius: 22),
        ],
      ),
    );
  }

  Widget _buildContent(HistoryProvider provider) {
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(left: 20, right: 20, top: 8, bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Sub-header Context
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Usage History',
                      style: GoogleFonts.bricolageGrotesque(
                        color: AquaFlowColors.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),
                    Text(
                      'Water & Contamination trends',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontSize: 12,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Amber Server Offline / Simulated Banner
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
                        height: 1.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Card 1: Reservoir Capacity (Water Level History)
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'RESERVOIR CAPACITY',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textSecondary,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Water Level History (Average %)',
                            style: GoogleFonts.bricolageGrotesque(
                              color: AquaFlowColors.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (provider.summary != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AquaFlowColors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(9999),
                        ),
                        child: Text(
                          'Avg: ${provider.summary!.avgLevel.toStringAsFixed(0)}%',
                          style: GoogleFonts.dmSans(
                            color: AquaFlowColors.primary,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),

                // 7 Days Vertical Columns View OR 30 Days Line
                provider.selectedDays == 7
                    ? _build7DayBars(provider)
                    : SizedBox(
                        height: 150,
                        child: _buildWaterLevelChart(provider),
                      ),
                const SizedBox(height: 12),

                // Scale Reference Legend
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Floor: ${AquaFlowConstants.pumpAutoOnLevel.toStringAsFixed(0)}% Min Reserve',
                      style: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 10),
                    ),
                    Text(
                      'Ceiling: ${AquaFlowConstants.pumpAutoOffLevel.toStringAsFixed(0)}% Safe Max',
                      style: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 10),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Card 2: TDS Dissolved Solids (ppm)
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'PURITY METRIC',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textSecondary,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'TDS Dissolved Solids (ppm)',
                            style: GoogleFonts.bricolageGrotesque(
                              color: AquaFlowColors.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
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
                        provider.summary != null
                            ? 'Avg: ${provider.summary!.avgTds.toStringAsFixed(0)} ppm'
                            : 'Limit: ${AquaFlowConstants.tdsAlertThreshold.toInt()} ppm',
                        style: GoogleFonts.dmSans(
                          color: AquaFlowColors.chartTds,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 140,
                  child: _buildTdsChart(provider),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Card 3: Turbidity History (NTU)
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'CONTAMINATION METRIC',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textSecondary,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Turbidity History (NTU)',
                            style: GoogleFonts.bricolageGrotesque(
                              color: AquaFlowColors.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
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
                        'Limit: ${AquaFlowConstants.turbidityAlert.toInt()} NTU',
                        style: GoogleFonts.dmSans(
                          color: AquaFlowColors.chartTurbidity,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 140,
                  child: _buildTurbidityChart(provider),
                ),
              ],
            ),
          ),
          if (provider.summary != null) ...[
            const SizedBox(height: 16),
            _buildSummaryCard(provider.summary!, provider.selectedDays),
          ],
        ],
      ),
    );
  }

  Widget _buildSummaryCard(HistorySummary summary, int days) {
    return Container(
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
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: const BoxDecoration(
                  color: AquaFlowColors.surfaceContainerLow,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.analytics_outlined, size: 18, color: AquaFlowColors.primary),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'SUMMARY METRICS',
                    style: GoogleFonts.dmSans(
                      color: AquaFlowColors.textSecondary,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                    ),
                  ),
                  Text(
                    'Aggregated $days-Day Statistics',
                    style: GoogleFonts.bricolageGrotesque(
                      color: AquaFlowColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          _buildSummaryRow('Average Water Level', '${summary.avgLevel.toStringAsFixed(0)}%', AquaFlowColors.primary),
          const Divider(color: AquaFlowColors.borderSubtle, height: 20),
          _buildSummaryRow('Average TDS Solids', '${summary.avgTds.toStringAsFixed(0)} ppm', AquaFlowColors.chartTds),
          const Divider(color: AquaFlowColors.borderSubtle, height: 20),
          _buildSummaryRow('Total Pump Cycles', pluralize(summary.totalPumpCycles, 'cycle'), AquaFlowColors.primaryContainer),
          const Divider(color: AquaFlowColors.borderSubtle, height: 20),
          _buildSummaryRow(
            'Safety Alerts Triggered',
            pluralize(summary.totalQualityAlerts, 'alert'),
            summary.totalQualityAlerts > 0 ? AquaFlowColors.dangerRed : AquaFlowColors.secondary,
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryRow(String label, String value, Color valueColor) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: GoogleFonts.dmSans(
            color: AquaFlowColors.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        Text(
          value,
          style: GoogleFonts.dmSans(
            color: valueColor,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _build7DayBars(HistoryProvider provider) {
    final daily = provider.dailyData;

    return Column(
      children: [
        SizedBox(
          height: 140,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: List.generate(
              daily.length > 7 ? 7 : daily.length,
              (index) {
                final item = daily[daily.length - 1 - index];
                final pct = item.avgWaterLevel.clamp(0.0, 100.0);
                final isToday = index == 0;
                final dateStr = DateFormat('dd/MM').format(item.date);

                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          '${pct.toInt()}%',
                          style: GoogleFonts.dmSans(
                            color: isToday ? AquaFlowColors.primary : AquaFlowColors.textMuted,
                            fontSize: 9,
                            fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Expanded(
                          child: Container(
                            decoration: BoxDecoration(
                              color: AquaFlowColors.surfaceContainerHigh,
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                            ),
                            alignment: Alignment.bottomCenter,
                            child: FractionallySizedBox(
                              heightFactor: (pct / 100.0).clamp(0.05, 1.0),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: isToday
                                      ? AquaFlowColors.primary
                                      : AquaFlowColors.primaryContainer,
                                  borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          dateStr,
                          style: GoogleFonts.dmSans(
                            color: isToday ? AquaFlowColors.primary : AquaFlowColors.textMuted,
                            fontSize: 10,
                            fontWeight: isToday ? FontWeight.w700 : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ).reversed.toList(),
          ),
        ),
      ],
    );
  }

  // ── Daily trend charts ─────────────────────────────────────────────────────
  // One builder for the three daily-average charts. Fixes: the TDS/turbidity
  // charts had no y-range, so flat data collapsed the axis to a single label
  // and the 500 ppm / 10 NTU limit lines fell outside the visible area.

  static double _niceMax(double observedMax, double floor, double step) {
    final target = observedMax * 1.15;
    if (target <= floor) return floor;
    return (target / step).ceil() * step;
  }

  Widget _buildDailyChart({
    required List<DailyDataPoint> daily,
    required double Function(DailyDataPoint d) valueOf,
    required Color color,
    required String unit,
    required int decimals,
    required String emptyText,
    double? threshold,
    String? thresholdLabel,
    double? fixedMax,
    double floorMax = 0,
    double step = 1,
    double reservedLeft = 32,
    String Function(double v)? leftLabel,
  }) {
    if (daily.isEmpty) {
      return Center(
        child: Text(emptyText, style: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 12)),
      );
    }

    final values = daily.map(valueOf).toList();
    final spots = daily.length == 1
        ? [FlSpot(0, values.first), FlSpot(1, values.first)]
        : [for (var i = 0; i < values.length; i++) FlSpot(i.toDouble(), values[i])];
    final maxX = daily.length == 1 ? 1.0 : (daily.length - 1).toDouble();
    final observedMax = values.reduce((a, b) => a > b ? a : b);
    final maxY = fixedMax ?? _niceMax(observedMax, floorMax, step);
    final interval = fixedMax != null ? fixedMax / 4 : ((maxY / 3) / step).ceil() * step;
    final dateFmt = DateFormat('dd/MM');
    final labelStyle = GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 9);

    DailyDataPoint pointAt(double x) {
      final idx = x.round().clamp(0, daily.length - 1);
      return daily[idx];
    }

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: maxX,
        minY: 0,
        maxY: maxY,
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: interval,
          getDrawingHorizontalLine: (_) => FlLine(color: AquaFlowColors.borderSubtle, strokeWidth: 1, dashArray: [4, 4]),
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
              getTitlesWidget: (v, _) {
                final isStep = (v / interval - (v / interval).round()).abs() < 0.001;
                if (v > maxY || !isStep) return const SizedBox.shrink();
                return Text(leftLabel != null ? leftLabel(v) : '${v.toInt()}', style: labelStyle);
              },
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 22,
              interval: 1,
              getTitlesWidget: (v, meta) {
                if (daily.length == 1) {
                  return v == 0
                      ? Padding(padding: const EdgeInsets.only(top: 6), child: Text(dateFmt.format(daily.first.date), style: labelStyle))
                      : const SizedBox.shrink();
                }
                final i = v.round();
                final last = daily.length - 1;
                final mid = last ~/ 2;
                final show = i == 0 || i == last || (daily.length >= 5 && i == mid);
                if (!show || (v - i).abs() > 0.01) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(dateFmt.format(daily[i].date), style: labelStyle),
                );
              },
            ),
          ),
        ),
        borderData: FlBorderData(show: false),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => AquaFlowColors.textPrimary,
            tooltipBorderRadius: BorderRadius.circular(10),
            getTooltipItems: (touched) => touched.map((t) {
              final d = pointAt(t.x);
              return LineTooltipItem(
                '${t.y.toStringAsFixed(decimals)}$unit\n',
                GoogleFonts.dmSans(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                children: [
                  TextSpan(
                    text: DateFormat('EEE, d MMM').format(d.date),
                    style: GoogleFonts.dmSans(color: Colors.white70, fontSize: 10),
                  ),
                ],
              );
            }).toList(),
          ),
        ),
        extraLinesData: ExtraLinesData(
          horizontalLines: [
            if (threshold != null)
              HorizontalLine(
                y: threshold,
                color: AquaFlowColors.dangerRed.withValues(alpha: 0.7),
                strokeWidth: 1.2,
                dashArray: [4, 4],
                label: HorizontalLineLabel(
                  show: thresholdLabel != null,
                  alignment: Alignment.topRight,
                  style: GoogleFonts.dmSans(color: AquaFlowColors.dangerRed, fontSize: 9, fontWeight: FontWeight.w700),
                  labelResolver: (_) => thresholdLabel ?? '',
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
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [color.withValues(alpha: 0.25), color.withValues(alpha: 0.0)],
              ),
            ),
            dotData: FlDotData(show: daily.length <= 7),
          ),
        ],
      ),
    );
  }

  Widget _buildWaterLevelChart(HistoryProvider provider) {
    return _buildDailyChart(
      daily: provider.dailyData,
      valueOf: (d) => d.avgWaterLevel,
      color: AquaFlowColors.primary,
      unit: '%',
      decimals: 0,
      emptyText: 'No historical data',
      fixedMax: 100,
      reservedLeft: 34,
      leftLabel: (v) => '${v.toInt()}%',
    );
  }

  Widget _buildTdsChart(HistoryProvider provider) {
    return _buildDailyChart(
      daily: provider.dailyData,
      valueOf: (d) => d.avgTdsPpm,
      color: AquaFlowColors.chartTds,
      unit: ' ppm',
      decimals: 0,
      emptyText: 'No TDS data',
      threshold: AquaFlowConstants.tdsAlertThreshold,
      thresholdLabel: 'Limit ${AquaFlowConstants.tdsAlertThreshold.toInt()}',
      floorMax: AquaFlowConstants.tdsAlertThreshold * 1.2,
      step: 100,
      reservedLeft: 34,
    );
  }

  Widget _buildTurbidityChart(HistoryProvider provider) {
    return _buildDailyChart(
      daily: provider.dailyData,
      valueOf: (d) => d.avgTurbidityNtu,
      color: AquaFlowColors.chartTurbidity,
      unit: ' NTU',
      decimals: 1,
      emptyText: 'No turbidity data',
      threshold: AquaFlowConstants.turbidityAlert,
      thresholdLabel: 'Limit ${AquaFlowConstants.turbidityAlert.toInt()}',
      floorMax: AquaFlowConstants.turbidityAlert * 1.2,
      step: 5,
      reservedLeft: 28,
    );
  }
}
