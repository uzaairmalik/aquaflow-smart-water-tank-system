import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/theme_config.dart';
import '../providers/history_provider.dart';
import '../widgets/common/loading_indicator.dart';
import '../widgets/history/level_history_chart.dart';
import '../widgets/history/quality_history_chart.dart';
import '../widgets/history/event_timeline.dart';
import '../widgets/history/date_range_selector.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  DateRangeOption _selectedRange = DateRangeOption.week;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<HistoryProvider>().fetchHistory();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        title: const Text(
          'History',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: AppColors.textPrimary),
            onPressed: () => context.read<HistoryProvider>().fetchHistory(),
          ),
        ],
      ),
      body: Consumer<HistoryProvider>(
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
                DateRangeSelector(
                  selected: _selectedRange,
                  onChanged: (range) {
                    setState(() => _selectedRange = range);
                    final historyProvider = context.read<HistoryProvider>();
                    switch (range) {
                      case DateRangeOption.week:
                        historyProvider.setDateRange(DateRange.week);
                        break;
                      case DateRangeOption.month:
                        historyProvider.setDateRange(DateRange.month);
                        break;
                      case DateRangeOption.custom:
                        break;
                    }
                  },
                ),
                const SizedBox(height: 20),
                if (provider.history.isNotEmpty) ...[
                  LevelHistoryChart(
                    dailyLevels: _buildDailyLevels(provider),
                    days: _selectedRange == DateRangeOption.week ? 7 : 30,
                  ),
                  const SizedBox(height: 16),
                  QualityHistoryChart(
                    tdsData: provider.tdsTimeline,
                    turbidityData: provider.turbidityTimeline,
                  ),
                  const SizedBox(height: 16),
                  EventTimeline(
                    events: _buildEvents(provider),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Map<String, double> _buildDailyLevels(HistoryProvider provider) {
    final dailyAverages = provider.dailyAverages;
    final Map<String, double> result = {};

    for (var entry in dailyAverages) {
      final key = '${entry.key.month}/${entry.key.day}';
      result[key] = entry.value;
    }

    return result;
  }

  List<EventItem> _buildEvents(HistoryProvider provider) {
    final events = <EventItem>[];
    final history = provider.history.reversed.toList();

    for (var reading in history.take(10)) {
      if (reading.pumpOn) {
        events.add(EventItem(
          title: 'Pump turned ON',
          subtitle: 'Level at ${reading.waterLevel.toStringAsFixed(0)}%',
          timestamp: reading.timestamp,
          icon: Icons.power,
          color: AppColors.accent,
        ));
      } else if (reading.waterLevel > 90) {
        events.add(EventItem(
          title: 'Pump turned OFF',
          subtitle: 'Level at ${reading.waterLevel.toStringAsFixed(0)}%',
          timestamp: reading.timestamp,
          icon: Icons.power_off,
          color: AppColors.danger,
        ));
      }
      if (reading.tds > 480) {
        events.add(EventItem(
          title: 'TDS spike detected',
          subtitle: '${reading.tds.toStringAsFixed(0)} ppm',
          timestamp: reading.timestamp,
          icon: Icons.warning,
          color: AppColors.warning,
        ));
      }
    }

    return events;
  }
}