import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:aquaflow_mobile/models/ml_prediction.dart';
import 'package:aquaflow_mobile/providers/notification_center_provider.dart';
import 'package:aquaflow_mobile/providers/auth_provider.dart';
import 'package:aquaflow_mobile/providers/prediction_provider.dart';
import 'package:aquaflow_mobile/screens/predictions/predictions_screen.dart';

class _FakePredictionProvider extends PredictionProvider {
  _FakePredictionProvider(this._pred);
  final MLPrediction _pred;

  @override
  MLPrediction? get prediction => _pred;
}

Future<void> _pump(WidgetTester tester, Map<String, dynamic> json) async {
  tester.view.physicalSize = const Size(1280, 3600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<PredictionProvider>(
          create: (_) => _FakePredictionProvider(MLPrediction.fromJson(json))),
      ChangeNotifierProvider(create: (_) => AuthProvider()),
      ChangeNotifierProvider(create: (_) => NotificationCenterProvider()),
    ],
    child: const MaterialApp(home: PredictionsScreen()),
  ));
  await tester.pump();
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('missing values are shown as unavailable, never as numbers',
      (tester) async {
    await _pump(tester, {
      'current_level': 89.46,
      'hours_until_empty': null,
      'usage_rate_per_hour': null,
      'recommended_pump_time': null,
      'estimated_fill_duration_minutes': 0,
      'anomaly_detected': true,
      'updated': DateTime.now().toUtc().toIso8601String(),
      'stale': true,
      'reading_timestamp': DateTime.now()
          .toUtc()
          .subtract(const Duration(days: 3, hours: 1))
          .toIso8601String(),
    });

    expect(find.text('No estimate available'), findsOneWidget);
    expect(find.text('89'), findsNothing);
    expect(find.text('Usage rate: not available'), findsOneWidget);
    expect(find.text('No fill needed'), findsOneWidget);
    expect(find.text('Old Sensor Data'), findsOneWidget);
    expect(find.text('3D STALE'), findsOneWidget);
    expect(find.textContaining('Continuous Draw'), findsNothing);
  });

  testWidgets('a real estimate is still shown', (tester) async {
    await _pump(tester, {
      'hours_until_empty': 4.5,
      'usage_rate_per_hour': 2.8,
      'recommended_pump_time': '18:30',
      'estimated_fill_duration_minutes': 45,
      'updated': DateTime.now().toUtc().toIso8601String(),
    });

    expect(find.text('4'), findsOneWidget);
    expect(find.text('30'), findsOneWidget);
    expect(find.text('ACTIVE RUNWAY'), findsOneWidget);
    expect(find.text('Usage rate: 2.8% / hr'), findsOneWidget);
    expect(find.text('45 minutes'), findsOneWidget);
    expect(find.text('Old Sensor Data'), findsNothing);
  });
}
