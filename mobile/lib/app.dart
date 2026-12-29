// lib/app.dart
// AquaFlow Main App and Navigation Container (Stitch UI 2.0 Warm Porcelain)

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'config/theme_config.dart';
import 'providers/dashboard_provider.dart';
import 'providers/quality_provider.dart';
import 'providers/prediction_provider.dart';
import 'providers/history_provider.dart';
import 'providers/control_provider.dart';
import 'providers/settings_provider.dart';
import 'providers/auth_provider.dart';
import 'providers/notification_center_provider.dart';
import 'widgets/auth_gate.dart';
import 'screens/dashboard/dashboard_screen.dart';
import 'screens/water_quality/water_quality_screen.dart';
import 'screens/predictions/predictions_screen.dart';
import 'screens/history/history_screen.dart';
import 'screens/remote_control/remote_control_screen.dart';
import 'screens/settings/settings_screen.dart';
import 'screens/notifications/notifications_screen.dart';
import 'screens/notifications/notification_detail_screen.dart';

// GlobalKey for navigation from notification handler
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

// GlobalKey for showing SnackBars reliably from anywhere
final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

// Global tab index notifier — changed by FCM handler to navigate tabs
final ValueNotifier<int> notificationTabIndex = ValueNotifier<int>(-1);

// History key of a tapped notification whose detail page should open on top
// of the relevant tab. Consumed by MainScreen (also after login/cold start).
final ValueNotifier<String?> pendingNotificationKey = ValueNotifier<String?>(null);

class AquaFlowApp extends StatelessWidget {
  const AquaFlowApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => DashboardProvider()),
        ChangeNotifierProvider(create: (_) => QualityProvider()),
        ChangeNotifierProvider(create: (_) => PredictionProvider()),
        ChangeNotifierProvider(create: (_) => HistoryProvider()),
        ChangeNotifierProvider(create: (_) => ControlProvider()),
        ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ChangeNotifierProvider(create: (_) => NotificationCenterProvider()),
      ],
      child: MaterialApp(
        title: 'AquaFlow',
        theme: AquaFlowTheme.lightTheme,
        navigatorKey: navigatorKey,
        scaffoldMessengerKey: scaffoldMessengerKey,
        debugShowCheckedModeBanner: false,
        home: const AuthGate(),
        routes: {
          '/settings': (context) => const SettingsScreen(),
          '/notifications': (context) => const NotificationsScreen(),
        },
      ),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _selectedIndex = 0;
  final Set<int> _loadedIndices = {0}; // Only load Tab 0 (Dashboard) at startup

  @override
  void initState() {
    super.initState();
    notificationTabIndex.addListener(_onNotificationTabChange);
    pendingNotificationKey.addListener(_onPendingNotification);
    // A notification tapped while the app was closed can set the tab index
    // before this screen exists (during the splash/login). Consume it now,
    // otherwise the tap would never navigate.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _onNotificationTabChange();
      _onPendingNotification();
    });
  }

  bool _openingNotification = false;

  /// Opens the tapped notification's detail page on top of the tab that
  /// [_onNotificationTabChange] just selected.
  Future<void> _onPendingNotification() async {
    final key = pendingNotificationKey.value;
    if (key == null || _openingNotification || !mounted) return;
    _openingNotification = true;
    pendingNotificationKey.value = null;
    try {
      final center = context.read<NotificationCenterProvider>();
      // The entry may have been written by a background isolate moments ago.
      await center.load();
      if (!mounted) return;
      final item = center.findByKey(key);
      if (item == null) return; // Tab switch alone is the fallback.
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => NotificationDetailScreen(notification: item),
        ),
      );
    } finally {
      _openingNotification = false;
    }
  }

  void _onNotificationTabChange() {
    final idx = notificationTabIndex.value;
    if (idx >= 0 && idx < _screens.length) {
      setState(() {
        _selectedIndex = idx;
        _loadedIndices.add(idx);
      });
      notificationTabIndex.value = -1;
    }
  }

  @override
  void dispose() {
    notificationTabIndex.removeListener(_onNotificationTabChange);
    pendingNotificationKey.removeListener(_onPendingNotification);
    super.dispose();
  }

  // The 5 bottom nav tab screens — IndexedStack preserves state once loaded
  final List<Widget> _screens = const [
    DashboardScreen(),
    WaterQualityScreen(),
    PredictionsScreen(),
    HistoryScreen(),
    RemoteControlScreen(),
  ];

  void _onTabTapped(int index) {
    if (index == _selectedIndex) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectedIndex = index;
      _loadedIndices.add(index);
    });
  }

  Widget _buildBottomBar(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AquaFlowColors.surfaceCard, // #FFFFFF
        border: Border(
          top: BorderSide(
            color: AquaFlowColors.borderSubtle, // #E2E4DE
            width: 1.0,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Color(0x0A0F1D23),
            blurRadius: 12,
            offset: Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildNavItem(0, Icons.water_drop_rounded, 'Home'),
              _buildNavItem(1, Icons.opacity_rounded, 'Quality'),
              _buildNavItem(2, Icons.ssid_chart_rounded, 'Predict'),
              _buildNavItem(3, Icons.history_rounded, 'History'),
              _buildNavItem(4, Icons.power_settings_new_rounded, 'Control'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(int index, IconData icon, String label) {
    final isSelected = _selectedIndex == index;

    return Expanded(
      child: Semantics(
        button: true,
        selected: isSelected,
        label: '$label tab',
        excludeSemantics: true,
        child: GestureDetector(
          onTap: () => _onTabTapped(index),
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: isSelected
                  ? AquaFlowColors.surfaceContainerLow
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedScale(
                  scale: isSelected ? 1.08 : 1.0,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutBack,
                  child: Icon(
                    icon,
                    color: isSelected
                        ? AquaFlowColors.primary
                        : AquaFlowColors.textSecondary,
                    size: 22,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: GoogleFonts.dmSans(
                    color: isSelected
                        ? AquaFlowColors.primary
                        : AquaFlowColors.textSecondary,
                    fontSize: 10,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: false,
      body: IndexedStack(
        index: _selectedIndex,
        children: List.generate(_screens.length, (index) {
          if (_loadedIndices.contains(index)) {
            return _screens[index];
          }
          return const SizedBox.shrink();
        }),
      ),
      bottomNavigationBar: _buildBottomBar(context),
    );
  }
}
