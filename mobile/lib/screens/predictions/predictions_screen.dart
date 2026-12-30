// lib/screens/predictions/predictions_screen.dart
// AquaFlow ML Predictions & Countdown (Stitch UI 2.0 Warm Porcelain)

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme_config.dart';
import '../../config/app_constants.dart';
import '../../providers/prediction_provider.dart';
import '../../widgets/loading_shimmer.dart';
import '../../widgets/aquaflow_background.dart';
import '../../widgets/aquaflow_header.dart';
import '../../utils/formatters.dart';

class PredictionsScreen extends StatefulWidget {
  const PredictionsScreen({super.key});

  @override
  State<PredictionsScreen> createState() => _PredictionsScreenState();
}

class _PredictionsScreenState extends State<PredictionsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final provider = context.read<PredictionProvider>();
      if (provider.prediction == null && !provider.isLoading) {
        provider.fetchPrediction();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PredictionProvider>();

    return Scaffold(
      backgroundColor: AquaFlowColors.background,
      appBar: const AquaFlowHeader(section: 'PREDICT'),
      body: AquaFlowBackground(
        // Skeleton only before the first prediction arrives. Previously every
        // Sync/refresh blanked the whole screen back to the skeleton.
        child: provider.prediction == null
            ? (provider.errorMessage == null
                ? _buildLoadingState()
                : _buildErrorState(provider))
            : RefreshIndicator(
                onRefresh: () {
                  HapticFeedback.lightImpact();
                  return provider.fetchPrediction();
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
          LoadingShimmer(height: 190, borderRadius: 22),
          SizedBox(height: 16),
          LoadingShimmer(height: 140, borderRadius: 22),
          SizedBox(height: 16),
          LoadingShimmer(height: 140, borderRadius: 22),
        ],
      ),
    );
  }

  Widget _buildErrorState(PredictionProvider provider) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.cloud_off_rounded, color: AquaFlowColors.warningOrange, size: 64),
            const SizedBox(height: 16),
            Text(
              provider.errorMessage!,
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(color: AquaFlowColors.textSecondary, fontSize: 14),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AquaFlowColors.primaryContainer,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                elevation: 0,
              ),
              onPressed: () => provider.fetchPrediction(),
              icon: const Icon(Icons.refresh),
              label: Text(
                'Retry Connection',
                style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(PredictionProvider provider) {
    final pred = provider.prediction!;
    final isStale = AquaFlowConstants.arePredictionsStale(pred.generatedAt);
    // Clamp: a server timestamp slightly ahead of the phone clock must not
    // produce "-3 mins ago".
    final rawAge = DateTime.now().difference(pred.generatedAt);
    final age = rawAge.isNegative ? Duration.zero : rawAge;
    final ageText = formatAgeLong(age);

    final hours = pred.hoursUntilEmpty;
    final minutes = pred.minutesUntilEmpty;
    final hasEstimate = hours != null && minutes != null;
    final h = hasEstimate ? hours.floor() : 0;
    final m = hasEstimate ? (minutes - (h * 60)).abs() : 0;
    final countdownColor = AquaFlowConstants.getCountdownColor(hours ?? 0);

    final usageRate = pred.usageRatePercentPerHour;
    final fillMinutes = pred.estimatedFillDurationMinutes;
    final mae = pred.modelMae;

    // A forecast generated just now can still rest on a days-old reading.
    final readingAt = pred.readingTimestamp;
    final staleAge = pred.isSensorDataStale && readingAt != null
        ? DateTime.now().difference(readingAt)
        : age;
    final staleMinutes = staleAge.isNegative ? 0 : staleAge.inMinutes;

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
                      'ML Predictions',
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
                          decoration: const BoxDecoration(
                            color: AquaFlowColors.secondary,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Next-step forecast · anomaly detection',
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
              provider.isLoading
                  ? const Padding(
                      padding: EdgeInsets.all(13),
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: AquaFlowColors.primaryContainer,
                        ),
                      ),
                    )
                  : IconButton(
                      tooltip: 'Sync predictions',
                      icon: const Icon(Icons.sync, color: AquaFlowColors.textSecondary, size: 22),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        provider.fetchPrediction();
                      },
                    ),
            ],
          ),
          const SizedBox(height: 16),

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
          ] else if (isStale || pred.isSensorDataStale) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AquaFlowColors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.find_replace, color: AquaFlowColors.textPrimary, size: 18),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                pred.isSensorDataStale
                                    ? 'Old Sensor Data'
                                    : 'Telemetry Lag Detected',
                                style: GoogleFonts.dmSans(
                                  color: AquaFlowColors.textPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              // Truncate like the "x hours ago" text below so
                              // the two never disagree (4.6 h was "5H" vs "4 hours").
                              pred.isSensorDataStale && readingAt == null
                                  ? 'STALE'
                                  : staleMinutes >= 1440
                                      ? '${staleMinutes ~/ 1440}D STALE'
                                      : staleMinutes >= 60
                                          ? '${staleMinutes ~/ 60}H STALE'
                                          : '${staleMinutes}M STALE',
                              style: GoogleFonts.dmSans(
                                color: AquaFlowColors.textMuted,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          pred.isSensorDataStale
                              ? (readingAt == null
                                  ? 'The sensor is not sending new readings. This forecast uses the last one received.'
                                  : 'The last sensor reading was ${formatAgeLong(staleAge)}. This forecast is based on it.')
                              : 'Prediction generated $ageText. Tap Sync to fetch the latest forecast.',
                          style: GoogleFonts.dmSans(
                            color: AquaFlowColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      provider.fetchPrediction();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: AquaFlowColors.primary,
                        borderRadius: BorderRadius.circular(9999),
                      ),
                      child: Text(
                        'Sync',
                        style: GoogleFonts.dmSans(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Countdown Hero Card (Glazed Vessel / Tactile Porcelain Sensation)
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: AquaFlowColors.surfaceCard,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
              boxShadow: const [
                BoxShadow(color: Color(0x060F1D23), blurRadius: 10, offset: Offset(0, 4)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        'ESTIMATED WATER DURATION',
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          color: AquaFlowColors.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: AquaFlowColors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(9999),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: AquaFlowColors.primaryContainer,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            hasEstimate ? 'ACTIVE RUNWAY' : 'NO ESTIMATE',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textSecondary,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Hero Numeral Display
                if (!hasEstimate) ...[
                  Text(
                    'No estimate available',
                    style: GoogleFonts.bricolageGrotesque(
                      color: AquaFlowColors.textPrimary,
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'The server has not sent a time-until-empty estimate.',
                    style: GoogleFonts.dmSans(
                      color: AquaFlowColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ] else Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '$h',
                      style: GoogleFonts.bricolageGrotesque(
                        color: countdownColor,
                        fontSize: 44,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -1.0,
                        height: 1.0,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      h == 1 ? 'hr' : 'hrs',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '$m',
                      style: GoogleFonts.bricolageGrotesque(
                        color: countdownColor,
                        fontSize: 28,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.5,
                        height: 1.0,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      m == 1 ? 'min left' : 'mins left',
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Usage Burn Rate Indicator Row
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AquaFlowColors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(9999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.speed, color: AquaFlowColors.primaryContainer, size: 15),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                usageRate == null
                                    ? 'Usage rate: not available'
                                    : 'Usage rate: ${usageRate.toStringAsFixed(1)}% / hr',
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.dmSans(
                                  color: AquaFlowColors.primary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Smart Advice Card (Optimized Motor Timing)
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: AquaFlowColors.surfaceCard,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AquaFlowColors.borderSubtle, width: 1),
              boxShadow: const [
                BoxShadow(color: Color(0x060F1D23), blurRadius: 10, offset: Offset(0, 4)),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AquaFlowColors.secondaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Center(
                    child: Icon(Icons.lightbulb_outline, color: AquaFlowColors.secondary, size: 24),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              'Smart Advice',
                              style: GoogleFonts.bricolageGrotesque(
                                color: AquaFlowColors.textPrimary,
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: AquaFlowColors.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(9999),
                            ),
                            child: Text(
                              'RECOMMENDED',
                              style: GoogleFonts.dmSans(
                                color: AquaFlowColors.textSecondary,
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Recommended schedule based on water consumption forecast:',
                        style: GoogleFonts.dmSans(
                          color: AquaFlowColors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Highlights Box
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AquaFlowColors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      const Icon(Icons.schedule, color: AquaFlowColors.primaryContainer, size: 16),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Optimal start',
                                          style: GoogleFonts.dmSans(color: AquaFlowColors.textSecondary, fontSize: 13),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                  pred.pumpOnRecommendationTime ?? 'Not available',
                                  textAlign: TextAlign.end,
                                  style: GoogleFonts.dmSans(
                                    color: AquaFlowColors.textPrimary,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                ),
                              ],
                            ),
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Divider(height: 1, color: AquaFlowColors.borderSubtle),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      const Icon(Icons.timelapse, color: AquaFlowColors.secondary, size: 16),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Estimated Fill Time',
                                          style: GoogleFonts.dmSans(color: AquaFlowColors.textSecondary, fontSize: 13),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  fillMinutes == null
                                      ? 'Not available'
                                      : fillMinutes == 0
                                          ? 'No fill needed'
                                          : '$fillMinutes minutes',
                                  style: GoogleFonts.dmSans(
                                    color: AquaFlowColors.secondary,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Flow Health & Anomaly Filter Card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: pred.anomalyDetected ? AquaFlowColors.errorContainer : AquaFlowColors.surfaceCard,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: pred.anomalyDetected ? AquaFlowColors.dangerRed.withValues(alpha: 0.3) : AquaFlowColors.borderSubtle,
                width: 1,
              ),
              boxShadow: const [
                BoxShadow(color: Color(0x060F1D23), blurRadius: 8, offset: Offset(0, 2)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'FLOW HEALTH & ANOMALY FILTER',
                  style: GoogleFonts.dmSans(
                    color: pred.anomalyDetected ? AquaFlowColors.onErrorContainer : AquaFlowColors.textSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      pred.anomalyDetected ? Icons.warning_rounded : Icons.check_circle_rounded,
                      color: pred.anomalyDetected ? AquaFlowColors.error : AquaFlowColors.safeGreen,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pred.anomalyDetected ? 'Anomaly Detected' : 'No Flow Anomalies Detected',
                            style: GoogleFonts.bricolageGrotesque(
                              color: pred.anomalyDetected ? AquaFlowColors.onErrorContainer : AquaFlowColors.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            pred.anomalyDetected
                                ? (pred.anomalyDescription ?? 'The model flagged the latest reading as unusual.')
                                : 'Water consumption patterns look normal.',
                            style: GoogleFonts.dmSans(
                              color: pred.anomalyDetected ? AquaFlowColors.onErrorContainer.withValues(alpha: 0.85) : AquaFlowColors.textSecondary,
                              fontSize: 13,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Model Diagnostics Card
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
                Text(
                  'MODEL DIAGNOSTICS',
                  style: GoogleFonts.dmSans(
                    color: AquaFlowColors.textSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ML Engine',
                      style: GoogleFonts.dmSans(color: AquaFlowColors.textSecondary, fontSize: 13),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        pred.modelUsed,
                        textAlign: TextAlign.end,
                        style: GoogleFonts.dmSans(
                          color: AquaFlowColors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Divider(height: 1, color: AquaFlowColors.borderSubtle),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Mean abs. error (MAE)',
                      style: GoogleFonts.dmSans(color: AquaFlowColors.textSecondary, fontSize: 13),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        mae == null ? 'Not available' : '${mae.toStringAsFixed(2)} hours',
                        textAlign: TextAlign.end,
                        style: GoogleFonts.dmSans(
                          color: AquaFlowColors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Divider(height: 1, color: AquaFlowColors.borderSubtle),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Last Generated',
                      style: GoogleFonts.dmSans(color: AquaFlowColors.textSecondary, fontSize: 13),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        ageText,
                        textAlign: TextAlign.end,
                        style: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
