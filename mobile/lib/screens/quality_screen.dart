import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/theme_config.dart';
import '../providers/quality_provider.dart';
import '../widgets/common/loading_indicator.dart';
import '../widgets/quality/tds_chart.dart';
import '../widgets/quality/turbidity_chart.dart';
import '../widgets/quality/safety_banner.dart';
import '../widgets/quality/quality_detail_card.dart';

class QualityScreen extends StatefulWidget {
  const QualityScreen({super.key});

  @override
  State<QualityScreen> createState() => _QualityScreenState();
}

class _QualityScreenState extends State<QualityScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<QualityProvider>().fetchHistory(days: 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        title: const Text(
          'Water Quality',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        centerTitle: true,
      ),
      body: Consumer<QualityProvider>(
        builder: (context, provider, _) {
          if (provider.isLoading && provider.history.isEmpty) {
            return const SingleChildScrollView(
              padding: EdgeInsets.all(20),
              child: ChartLoading(),
            );
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (provider.currentQuality != null)
                  SafetyBanner(status: provider.currentQuality!.status),
                const SizedBox(height: 20),
                if (provider.history.isNotEmpty) ...[
                  TdsChart(data: provider.history),
                  const SizedBox(height: 16),
                  TurbidityChart(data: provider.history),
                  const SizedBox(height: 20),
                ],
                if (provider.currentQuality != null) ...[
                  QualityDetailCard(
                    title: 'Dissolved Solids',
                    value: provider.currentQuality!.tds.toStringAsFixed(0),
                    unit: 'ppm',
                    status: _getTdsStatus(provider.currentQuality!.tds),
                    statusColor: _getTdsColor(provider.currentQuality!.tds),
                    icon: Icons.science,
                  ),
                  const SizedBox(height: 12),
                  QualityDetailCard(
                    title: 'Water Clarity',
                    value: provider.currentQuality!.turbidity.toStringAsFixed(1),
                    unit: 'NTU',
                    status: _getTurbidityStatus(provider.currentQuality!.turbidity),
                    statusColor: _getTurbidityColor(provider.currentQuality!.turbidity),
                    icon: Icons.visibility,
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  String _getTdsStatus(double tds) {
    if (tds <= 300) return 'EXCELLENT';
    if (tds <= 500) return 'SAFE';
    if (tds <= 800) return 'CAUTION';
    return 'UNSAFE';
  }

  Color _getTdsColor(double tds) {
    if (tds <= 300) return AppColors.accent;
    if (tds <= 500) return AppColors.accent;
    if (tds <= 800) return AppColors.warning;
    return AppColors.danger;
  }

  String _getTurbidityStatus(double turbidity) {
    if (turbidity <= 1) return 'CRYSTAL CLEAR';
    if (turbidity <= 5) return 'CLEAR';
    if (turbidity <= 10) return 'HAZY';
    return 'CLOUDY';
  }

  Color _getTurbidityColor(double turbidity) {
    if (turbidity <= 1) return AppColors.accent;
    if (turbidity <= 5) return AppColors.accent;
    if (turbidity <= 10) return AppColors.warning;
    return AppColors.danger;
  }
}