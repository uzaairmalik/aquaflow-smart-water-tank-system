import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/theme_config.dart';
import '../config/constants.dart';
import '../providers/dashboard_provider.dart';
import '../providers/pump_control_provider.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        title: const Text(
          'Settings',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSection(
              'Notifications',
              [
                _buildSwitchTile(
                  'Push Notifications',
                  'Receive alerts for water quality and pump status',
                  true,
                  (value) {},
                ),
                _buildSwitchTile(
                  'Low Water Alerts',
                  'Get notified when tank level drops below 20%',
                  true,
                  (value) {},
                ),
                _buildSwitchTile(
                  'Quality Warnings',
                  'Get notified when TDS or turbidity exceeds limits',
                  true,
                  (value) {},
                ),
              ],
            ),
            const SizedBox(height: 20),
            _buildSection(
              'Thresholds',
              [
                _buildInfoTile('Low Water Level', '${AppConstants.waterLevelLow.toInt()}%'),
                _buildInfoTile('High Water Level', '${AppConstants.waterLevelHigh.toInt()}%'),
                _buildInfoTile('TDS Safe Limit', '${AppConstants.tdsSafeLimit.toInt()} ppm'),
                _buildInfoTile('Turbidity Limit', '${AppConstants.turbidityLimit.toInt()} NTU'),
              ],
            ),
            const SizedBox(height: 20),
            _buildSection(
              'About',
              [
                _buildInfoTile('App Version', '1.0.0'),
                _buildInfoTile('API Status', 'Connected'),
                _buildInfoTile('Last Sync', _getLastSync(context)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSection(String title, List<Widget> children) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title.toUpperCase(),
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.bold,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: children,
          ),
        ),
      ],
    );
  }

  Widget _buildSwitchTile(
    String title,
    String subtitle,
    bool value,
    Function(bool) onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
            activeThumbColor: AppColors.accent,
          ),
        ],
      ),
    );
  }

  Widget _buildInfoTile(String title, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 14,
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }

  String _getLastSync(BuildContext context) {
    final provider = context.watch<DashboardProvider>();
    if (provider.lastUpdated == null) return 'Never';
    final diff = DateTime.now().difference(provider.lastUpdated!);
    if (diff.inMinutes < 1) return 'Just now';
    return '${diff.inMinutes}m ago';
  }
}