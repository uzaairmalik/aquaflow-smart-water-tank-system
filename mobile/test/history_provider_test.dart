import 'package:flutter_test/flutter_test.dart';
import 'package:aquaflow_mobile/providers/history_provider.dart';

void main() {
  group('HistoryProvider Tests', () {
    test('Initial State is correct', () {
      final provider = HistoryProvider();
      expect(provider.dailyData, isEmpty);
      expect(provider.summary, isNull);
      expect(provider.isLoading, isFalse);
      expect(provider.errorMessage, isNull);
      expect(provider.selectedDays, equals(7));
    });

    test('fetchHistory handles API failure and falls back to mock data correctly (7 Days)', () async {
      final provider = HistoryProvider();
      
      // Act: fetch history
      await provider.fetchHistory(days: 7);

      // Assert
      expect(provider.isLoading, isFalse);
      expect(provider.selectedDays, equals(7));
      expect(provider.dailyData, isNotEmpty);

      if (provider.errorMessage != null) {
        expect(provider.errorMessage, contains('Server unreachable. Showing simulated history.'));
        expect(provider.dailyData.length, equals(7));

        // Verify aggregation results for the 7 days of mock data
        final summary = provider.summary;
        expect(summary, isNotNull);
        
        // Our generated level drops from 85 to 20, fills to 85, then 85 to 80.
        // Average level should be around 60-70% range.
        expect(summary!.avgLevel, greaterThan(50.0));
        expect(summary.avgLevel, lessThan(95.0));

        // Pump cycles should be counted. (2 cycles per day * 7 days = 14 cycles total)
        expect(summary.totalPumpCycles, equals(14));

        // Quality Alerts should be computed. Day 3 has high TDS, Day 4 has high Turbidity.
        expect(summary.totalQualityAlerts, greaterThan(0));
      } else {
        expect(provider.summary, isNotNull);
      }
    });

    test('fetchHistory handles API failure and falls back to mock data correctly (30 Days)', () async {
      final provider = HistoryProvider();
      
      // Act: fetch history for 30 days
      await provider.fetchHistory(days: 30);

      // Assert
      expect(provider.isLoading, isFalse);
      expect(provider.selectedDays, equals(30));
      expect(provider.dailyData, isNotEmpty);

      if (provider.errorMessage != null) {
        expect(provider.errorMessage, contains('Server unreachable. Showing simulated history.'));
        expect(provider.dailyData.length, equals(30));

        final summary = provider.summary;
        expect(summary, isNotNull);
        
        // Pump cycles for 30 days (2 cycles per day * 30 days = 60 cycles total)
        expect(summary!.totalPumpCycles, equals(60));
        expect(summary.totalQualityAlerts, greaterThan(0));
      } else {
        expect(provider.summary, isNotNull);
      }
    });
  });
}
