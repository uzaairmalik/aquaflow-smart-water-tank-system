import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/theme_config.dart';
import '../providers/prediction_provider.dart';
import '../widgets/common/loading_indicator.dart';
import '../widgets/predict/countdown_timer.dart';
import '../widgets/predict/pump_schedule_card.dart';
import '../widgets/predict/quality_forecast_chart.dart';
import '../widgets/predict/anomaly_status.dart';
import '../widgets/predict/model_info_footer.dart';

class PredictScreen extends StatefulWidget {
  const PredictScreen({super.key});

  @override
  State<PredictScreen> createState() => _PredictScreenState();
}

class _PredictScreenState extends State<PredictScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<PredictionProvider>().fetchPredictions();
      context.read<PredictionProvider>().startAutoRefresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        title: const Text(
          'Predictions',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: AppColors.textPrimary),
            onPressed: () => context.read<PredictionProvider>().fetchPredictions(),
          ),
        ],
      ),
      body: Consumer<PredictionProvider>(
        builder: (context, provider, _) {
          if (provider.isLoading && provider.prediction == null) {
            return const SingleChildScrollView(
              padding: EdgeInsets.all(20),
              child: ChartLoading(),
            );
          }

          final prediction = provider.prediction;
          if (prediction == null) {
            return const Center(
              child: Text(
                'No prediction data available',
                style: TextStyle(color: AppColors.textSecondary),
              ),
            );
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CountdownTimer(
                  duration: provider.timeUntilEmpty,
                  isUrgent: prediction.isUrgent,
                ),
                const SizedBox(height: 16),
                PumpScheduleCard(
                  recommendedTime: prediction.recommendedPumpOnTime,
                  estimatedFillMinutes: prediction.estimatedFillMinutes,
                ),
                const SizedBox(height: 16),
                QualityForecastChart(
                  tdsForecast: prediction.qualityForecast.map((e) => e.predictedTds).toList(),
                  turbidityForecast: prediction.qualityForecast.map((e) => e.predictedTurbidity).toList(),
                  isStable: !prediction.anomalyDetected,
                ),
                const SizedBox(height: 16),
                AnomalyStatus(
                  detected: prediction.anomalyDetected,
                  reason: prediction.anomalyReason,
                ),
                const SizedBox(height: 24),
                ModelInfoFooter(
                  modelVersion: prediction.modelVersion,
                  accuracy: prediction.modelAccuracy,
                  lastTrained: prediction.lastTrained,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}