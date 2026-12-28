import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/theme_config.dart';
import '../providers/dashboard_provider.dart';
import '../widgets/common/bottom_nav.dart';
import '../widgets/common/loading_indicator.dart';
import '../widgets/common/last_updated.dart';
import '../widgets/common/error_banner.dart';
import '../widgets/dashboard/water_gauge.dart';
import '../widgets/dashboard/sensor_card.dart';
import '../widgets/dashboard/pump_status_badge.dart';
import '../widgets/dashboard/quality_score_ring.dart';
import 'quality_screen.dart';
import 'predict_screen.dart';
import 'history_screen.dart';
import 'control_screen.dart';
import 'settings_screen.dart';
import 'alerts_screen.dart';
import '../providers/alerts_provider.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<DashboardProvider>().fetchCurrent();
      context.read<DashboardProvider>().startPolling();
      context.read<AlertsProvider>().fetchAlerts();
      context.read<AlertsProvider>().startPolling();
    });
  }

  @override
  void dispose() {
    // We can explicitly call stopPolling if the context is still valid,
    // though the provider's dispose handles it generally.
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: const [
          _DashboardContent(),
          QualityScreen(),
          PredictScreen(),
          HistoryScreen(),
          ControlScreen(),
        ],
      ),
      bottomNavigationBar: BottomNav(
        currentIndex: _currentIndex,
        onTap: (index) => setState(() => _currentIndex = index),
      ),
    );
  }
}

class _DashboardContent extends StatelessWidget {
  const _DashboardContent();

  @override
  Widget build(BuildContext context) {
    return Consumer<DashboardProvider>(
      builder: (context, provider, _) {
        return SafeArea(
          child: RefreshIndicator(
            onRefresh: () async {
              provider.refresh();
            },
            color: AppColors.accent,
            child: provider.isLoading && provider.current == null
                ? const DashboardLoading()
                : CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildHeader(provider, context),
                              if (provider.error != null && provider.current == null)
                                ErrorBanner(
                                  message: provider.error!,
                                  onRetry: () => provider.refresh(),
                                ),
                              const SizedBox(height: 24),
                              _buildSystemKPIs(provider),
                              const SizedBox(height: 20),
                              _buildWaterGauge(provider),
                              const SizedBox(height: 16),
                              _buildSensorCards(provider),
                              const SizedBox(height: 16),
                              _buildSensorMetricsGrid(provider),
                              const SizedBox(height: 16),
                              _buildQualityScore(provider),
                              const SizedBox(height: 16),
                              _buildPumpStatus(provider),
                              const SizedBox(height: 24),
                              LastUpdated(timestamp: provider.lastUpdated),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(DashboardProvider provider, BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'AquaFlow',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            Text(
              'Smart Water Management',
              style: TextStyle(
                fontSize: 14,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (provider.isOffline)
              Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.warning.withAlpha(26),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.wifi_off, size: 12, color: AppColors.warning),
                    SizedBox(width: 4),
                    Text(
                      'OFFLINE',
                      style: TextStyle(
                        color: AppColors.warning,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            Consumer<AlertsProvider>(
              builder: (context, alertsProvider, _) {
                final count = alertsProvider.unreadCount;
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.notifications_none_rounded, color: AppColors.textPrimary, size: 28),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (context) => const AlertsScreen()),
                      ),
                    ),
                    if (count > 0)
                      Positioned(
                        right: 8,
                        top: 8,
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: const BoxDecoration(
                            color: AppColors.danger,
                            shape: BoxShape.circle,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 16,
                            minHeight: 16,
                          ),
                          child: Text(
                            count.toString(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            IconButton(
              icon: const Icon(Icons.settings_outlined, color: AppColors.textPrimary, size: 26),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (context) => const SettingsScreen()),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSystemKPIs(DashboardProvider provider) {
    final bool isOffline = provider.isOffline;
    return Row(
      children: [
        Expanded(
          child: _buildKPICard(
            title: 'API Status',
            value: isOffline ? 'Offline' : 'Online',
            subtitle: isOffline ? 'N/A' : '45ms',
            isActive: !isOffline,
            activeColor: AppColors.accent,
            inactiveColor: AppColors.danger,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _buildKPICard(
            title: 'Cloud Sync',
            value: isOffline ? 'Offline' : 'Connected',
            subtitle: isOffline ? 'Stopped' : '2s ago',
            isActive: !isOffline,
            activeColor: AppColors.indigo,
            inactiveColor: AppColors.warning,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _buildKPICard(
            title: 'System Health',
            value: isOffline ? '85%' : '98%',
            subtitle: isOffline ? 'Degraded' : 'Normal',
            isActive: true,
            activeColor: isOffline ? AppColors.warning : AppColors.accent,
            inactiveColor: AppColors.danger,
          ),
        ),
      ],
    );
  }

  Widget _buildKPICard({
    required String title,
    required String value,
    required String subtitle,
    required bool isActive,
    required Color activeColor,
    required Color inactiveColor,
  }) {
    final Color displayColor = isActive ? activeColor : inactiveColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: displayColor.withAlpha(26), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: displayColor,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: displayColor.withAlpha(128),
                      blurRadius: 4,
                      spreadRadius: 1,
                    )
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  value,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSensorMetricsGrid(DashboardProvider provider) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'SECONDARY TELEMETRY',
          style: TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.bold,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _buildMetricTile(
                icon: '🌡️',
                label: 'Temperature',
                value: '28°C',
                color: AppColors.warning,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildMetricTile(
                icon: '📊',
                label: 'Flow Rate',
                value: '12 L/m',
                color: AppColors.accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _buildMetricTile(
                icon: '⚗️',
                label: 'pH Level',
                value: '7.2',
                color: AppColors.indigo,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildMetricTile(
                icon: '🏠',
                label: 'Tank Capacity',
                value: '1000L',
                color: AppColors.accent,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMetricTile({
    required String icon,
    required String label,
    required String value,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surface, width: 1),
      ),
      child: Column(
        children: [
          Text(
            icon,
            style: const TextStyle(fontSize: 24),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWaterGauge(DashboardProvider provider) {
    final level = provider.current?.waterLevel ?? 0;
    return Center(
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
        ),
        child: WaterGauge(percentage: level),
      ),
    );
  }

  Widget _buildSensorCards(DashboardProvider provider) {
    final tds = provider.current?.tds ?? 0;
    final turbidity = provider.current?.turbidity ?? 0;

    return Row(
      children: [
        Expanded(
          child: TdsSensorCard(tds: tds),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: TurbiditySensorCard(turbidity: turbidity),
        ),
      ],
    );
  }

  Widget _buildQualityScore(DashboardProvider provider) {
    final quality = provider.quality;
    if (quality == null) return const SizedBox.shrink();

    return QualityScoreRing(
      score: quality.score,
      label: quality.label,
    );
  }

  Widget _buildPumpStatus(DashboardProvider provider) {
    return PumpStatusBadge(
      isOn: provider.current?.pumpOn ?? false,
      lastUpdated: provider.lastUpdated != null
          ? _formatTime(provider.lastUpdated!)
          : null,
    );
  }

  String _formatTime(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    return '${diff.inHours}h ago';
  }
}