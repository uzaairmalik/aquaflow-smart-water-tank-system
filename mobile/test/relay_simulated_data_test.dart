// Verifies the relay module ignores the dashboard's offline MockData fallback:
// a simulated "fresh" reading must not mark the ESP32 ONLINE or enable Turn ON.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:aquaflow_mobile/models/auth_user.dart';
import 'package:aquaflow_mobile/models/pump_command.dart';
import 'package:aquaflow_mobile/models/sensor_reading.dart';
import 'package:aquaflow_mobile/providers/auth_provider.dart';
import 'package:aquaflow_mobile/providers/control_provider.dart';
import 'package:aquaflow_mobile/providers/dashboard_provider.dart';
import 'package:aquaflow_mobile/screens/remote_control/remote_control_screen.dart';

class _FakeAuthProvider extends AuthProvider {
  final AuthUser _fakeUser;
  _FakeAuthProvider(this._fakeUser);

  @override
  AuthUser? get user => _fakeUser;

  @override
  AuthStatus get status => AuthStatus.authenticated;
}

class _FakeDashboardProvider extends DashboardProvider {
  final SensorReading _fakeReading;
  final bool _simulated;
  _FakeDashboardProvider(this._fakeReading, {required bool simulated})
      : _simulated = simulated;

  @override
  SensorReading? get currentReading => _fakeReading;

  @override
  bool get isShowingSimulatedData => _simulated;

  @override
  Future<void> fetchCurrentReading() async {}
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  const adminUser = AuthUser(
    email: 'admin@example.com',
    username: 'admin',
    role: 'admin',
    token: 'tok',
  );

  Future<ControlProvider> pumpScreen(
    WidgetTester tester, {
    required bool simulated,
  }) async {
    final now = DateTime.now();
    final reading = SensorReading(
      id: 1001,
      timestamp: now.subtract(const Duration(seconds: 8)),
      waterLevelPercent: 68.5,
      tdsPpm: 245.0,
      turbidityNtu: 2.8,
      pumpState: false,
      qualityScore: 87,
    );
    final control = ControlProvider(
      sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 1),
      fetchLatestReadingFn: () async => reading,
      fetchAlertsFn: () async => [],
      now: () => now,
    );

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(
            value: _FakeAuthProvider(adminUser)),
        ChangeNotifierProvider<DashboardProvider>.value(
            value: _FakeDashboardProvider(reading, simulated: simulated)),
        ChangeNotifierProvider<ControlProvider>.value(value: control),
      ],
      child: const MaterialApp(home: RemoteControlScreen()),
    ));
    await tester.pump();
    await tester.pump();
    return control;
  }

  ElevatedButton button(WidgetTester tester, String label) {
    return tester.widget<ElevatedButton>(find.ancestor(
      of: find.text(label),
      matching: find.bySubtype<ElevatedButton>(),
    ));
  }

  testWidgets('simulated dashboard reading is ignored: CHECKING, Turn ON disabled',
      (tester) async {
    final control = await pumpScreen(tester, simulated: true);

    expect(control.latestReading, isNull);
    expect(control.deviceStatus, DeviceOnlineStatus.checking);
    expect(find.text('CHECKING'), findsOneWidget);
    expect(find.text('ONLINE'), findsNothing);
    expect(button(tester, 'Turn ON').onPressed, isNull);
    // OFF stays available to admins, as before.
    expect(button(tester, 'Turn OFF').onPressed, isNotNull);
    control.dispose();
  });

  testWidgets('live dashboard reading is still used: ONLINE, Turn ON enabled',
      (tester) async {
    final control = await pumpScreen(tester, simulated: false);

    expect(control.latestReading?.id, 1001);
    expect(find.text('ONLINE'), findsOneWidget);
    expect(button(tester, 'Turn ON').onPressed, isNotNull);
    control.dispose();
  });
}
