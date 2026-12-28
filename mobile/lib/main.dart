import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'config/theme_config.dart';
import 'services/api_service.dart';
import 'services/local_storage.dart';
import 'services/connectivity_service.dart';
import 'providers/dashboard_provider.dart';
import 'providers/quality_provider.dart';
import 'providers/prediction_provider.dart';
import 'providers/history_provider.dart';
import 'providers/pump_control_provider.dart';
import 'providers/alerts_provider.dart';
import 'app.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Set preferred orientations
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Set system UI overlay style
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: AppColors.primary,
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  // Initialize services
  final apiService = ApiService();
  final storage = await LocalStorage.init();
  final connectivityService = ConnectivityService();

  // Check connectivity
  await connectivityService.checkConnection();

  runApp(
    MultiProvider(
      providers: [
        Provider<ApiService>.value(value: apiService),
        Provider<LocalStorage>.value(value: storage),
        Provider<ConnectivityService>.value(value: connectivityService),
        ChangeNotifierProvider(
          create: (_) => DashboardProvider(
            apiService: apiService,
            storage: storage,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => QualityProvider(apiService: apiService),
        ),
        ChangeNotifierProvider(
          create: (_) => PredictionProvider(
            apiService: apiService,
            storage: storage,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => HistoryProvider(apiService: apiService),
        ),
        ChangeNotifierProvider(
          create: (_) => PumpControlProvider(apiService: apiService),
        ),
        ChangeNotifierProvider(
          create: (_) => AlertsProvider(apiService: apiService),
        ),
      ],
      child: const AquaFlowApp(),
    ),
  );
}