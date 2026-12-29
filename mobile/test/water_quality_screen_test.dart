import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:aquaflow_mobile/providers/quality_provider.dart';
import 'package:aquaflow_mobile/screens/water_quality/water_quality_screen.dart';

void main() {
  Widget createTestWidget(QualityProvider provider) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<QualityProvider>.value(value: provider),
      ],
      child: const MaterialApp(
        home: WaterQualityScreen(),
      ),
    );
  }

  testWidgets('Renders with real QualityProvider and mock data',
      (WidgetTester tester) async {
    final provider = QualityProvider();

    // Act: call fetchQualityData which will catch exception since API is offline and load mock history
    await provider.fetchQualityData();

    // Pump the widget
    await tester.pumpWidget(createTestWidget(provider));
    await tester.pump();

    // Verify charts and cards exist
    expect(find.text('TDS Trend (24h)'), findsOneWidget);
    expect(find.text('Clarity Trend (24h)'), findsOneWidget);
    expect(find.text('TDS VALUE'), findsOneWidget);
    expect(find.text('CLARITY'), findsOneWidget);

    // Clean up timer
    provider.stopAutoRefresh();
  });
}
