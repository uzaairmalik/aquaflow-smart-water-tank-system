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
  final AuthUser? _fakeUser;

  _FakeAuthProvider(this._fakeUser);

  @override
  AuthUser? get user => _fakeUser;

  @override
  AuthStatus get status =>
      _fakeUser != null ? AuthStatus.authenticated : AuthStatus.unauthenticated;
}

class _FakeDashboardProvider extends DashboardProvider {
  final SensorReading? _fakeReading;
  int fetchCount = 0;

  _FakeDashboardProvider(this._fakeReading);

  @override
  SensorReading? get currentReading => _fakeReading;

  @override
  Future<void> fetchCurrentReading() async {
    fetchCount++;
  }
}

SensorReading _reading({
  required int id,
  required DateTime timestamp,
  double waterLevel = 50.0,
  bool pumpState = false,
}) {
  return SensorReading(
    id: id,
    timestamp: timestamp,
    waterLevelPercent: waterLevel,
    tdsPpm: 240.0,
    turbidityNtu: 2.0,
    pumpState: pumpState,
    qualityScore: 90,
    temperatureCelsius: 25.0,
  );
}

Widget _wrapScreen({
  required ControlProvider controlProvider,
  required AuthProvider authProvider,
  required DashboardProvider dashboardProvider,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
      ChangeNotifierProvider<DashboardProvider>.value(value: dashboardProvider),
      ChangeNotifierProvider<ControlProvider>.value(value: controlProvider),
    ],
    child: const MaterialApp(
      home: RemoteControlScreen(),
    ),
  );
}

ElevatedButton _findElevatedButton(WidgetTester tester, String label) {
  final finder = find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ElevatedButton>(),
  );
  return tester.widget<ElevatedButton>(finder);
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
  const residentUser = AuthUser(
    email: 'res@aquaflow.com',
    username: 'resident',
    role: 'user',
    token: 'tok',
  );

  group('RemoteControlScreen Widget Tests', () {
    testWidgets('admin online idle: ONLINE badge, both buttons enabled, no fake presets',
        (tester) async {
      final now = DateTime.now();
      final reading = _reading(id: 10, timestamp: now);
      final controlProvider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 1),
        fetchLatestReadingFn: () async => reading,
        fetchAlertsFn: () async => [],
        now: () => now,
      );
      controlProvider.setCanControl(true);
      controlProvider.updateFromReading(reading);

      await tester.pumpWidget(_wrapScreen(
        controlProvider: controlProvider,
        authProvider: _FakeAuthProvider(adminUser),
        dashboardProvider: _FakeDashboardProvider(reading),
      ));
      await tester.pump();

      expect(find.text('ONLINE'), findsOneWidget);
      expect(find.text('LIVE ESP32'), findsNothing);
      expect(find.text('30m Pulse'), findsNothing);
      expect(find.text('Eco Flow'), findsNothing);
      expect(find.textContaining('take immediate effect'), findsNothing);

      expect(_findElevatedButton(tester, 'Turn ON').onPressed, isNotNull);
      expect(_findElevatedButton(tester, 'Turn OFF').onPressed, isNotNull);

      controlProvider.dispose();
    });

    testWidgets('admin offline: OFFLINE badge, last known label, ON disabled with reason, OFF enabled',
        (tester) async {
      final now = DateTime(2026, 12, 14, 12, 0, 0);
      final oldReading = _reading(
        id: 11221,
        timestamp: DateTime(2026, 10, 8, 7, 50, 46),
        pumpState: false,
      );
      final controlProvider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 2),
        fetchLatestReadingFn: () async => oldReading,
        fetchAlertsFn: () async => [],
        now: () => now,
      );
      controlProvider.setCanControl(true);
      controlProvider.updateFromReading(oldReading);

      await tester.pumpWidget(_wrapScreen(
        controlProvider: controlProvider,
        authProvider: _FakeAuthProvider(adminUser),
        dashboardProvider: _FakeDashboardProvider(oldReading),
      ));
      await tester.pump();

      expect(find.text('OFFLINE'), findsOneWidget);
      expect(find.text('LAST KNOWN MOTOR STATUS'), findsOneWidget);
      expect(find.textContaining('last known'), findsWidgets);
      expect(find.textContaining('Turn ON blocked'), findsOneWidget);

      expect(_findElevatedButton(tester, 'Turn ON').onPressed, isNull);
      expect(_findElevatedButton(tester, 'Turn OFF').onPressed, isNotNull);

      controlProvider.dispose();
    });

    testWidgets('resident (non-admin) can control the pump: both buttons enabled, no view-only notice',
        (tester) async {
      final now = DateTime.now();
      final reading = _reading(id: 20, timestamp: now, pumpState: true);
      final controlProvider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(),
        fetchLatestReadingFn: () async => reading,
        fetchAlertsFn: () async => [],
        now: () => now,
      );
      controlProvider.updateFromReading(reading);

      await tester.pumpWidget(_wrapScreen(
        controlProvider: controlProvider,
        authProvider: _FakeAuthProvider(residentUser),
        dashboardProvider: _FakeDashboardProvider(reading),
      ));
      await tester.pump();
      await tester.pump(); // let the post-frame sign-in sync run

      expect(controlProvider.canControl, isTrue);
      expect(find.text('Sign in to control the pump'), findsNothing);
      expect(find.text('RUNNING'), findsOneWidget);
      expect(_findElevatedButton(tester, 'Turn ON').onPressed, isNotNull);
      expect(_findElevatedButton(tester, 'Turn OFF').onPressed, isNotNull);

      controlProvider.dispose();
    });

    testWidgets('signed out: view-only notice shown, both buttons disabled, motor status visible',
        (tester) async {
      final now = DateTime.now();
      final reading = _reading(id: 21, timestamp: now, pumpState: true);
      final controlProvider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(),
        fetchLatestReadingFn: () async => reading,
        fetchAlertsFn: () async => [],
        now: () => now,
      );
      controlProvider.updateFromReading(reading);

      await tester.pumpWidget(_wrapScreen(
        controlProvider: controlProvider,
        authProvider: _FakeAuthProvider(null),
        dashboardProvider: _FakeDashboardProvider(reading),
      ));
      await tester.pump();

      expect(find.text('Sign in to control the pump'), findsOneWidget);
      expect(find.text('RUNNING'), findsOneWidget);
      expect(_findElevatedButton(tester, 'Turn ON').onPressed, isNull);
      expect(_findElevatedButton(tester, 'Turn OFF').onPressed, isNull);

      controlProvider.dispose();
    });

    testWidgets('waiting state disables buttons and displays elapsed counter',
        (tester) async {
      final now = DateTime.now();
      final reading = _reading(id: 30, timestamp: now, pumpState: false);
      final controlProvider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 3),
        fetchLatestReadingFn: () async => reading,
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(seconds: 4),
        commandTimeout: const Duration(seconds: 60),
      );
      controlProvider.setCanControl(true);
      controlProvider.updateFromReading(reading);

      await tester.pumpWidget(_wrapScreen(
        controlProvider: controlProvider,
        authProvider: _FakeAuthProvider(adminUser),
        dashboardProvider: _FakeDashboardProvider(reading),
      ));
      await tester.pump();

      await controlProvider.sendPumpCommand('ON');
      await tester.pump();

      expect(find.text('Awaiting pump state confirmation...'), findsOneWidget);
      expect(_findElevatedButton(tester, 'Turn ON').onPressed, isNull);
      expect(_findElevatedButton(tester, 'Turn OFF').onPressed, isNull);

      controlProvider.dispose();
    });

    testWidgets('a change seen only in readings is never shown as confirmed',
        (tester) async {
      var now = DateTime.now();
      var current = _reading(id: 40, timestamp: now, pumpState: false);
      final dashProvider = _FakeDashboardProvider(current);

      final controlProvider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 4),
        fetchLatestReadingFn: () async => current,
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(milliseconds: 20),
        commandTimeout: const Duration(seconds: 2),
        cooldownDuration: Duration.zero,
      );
      controlProvider.setCanControl(true);
      controlProvider.updateFromReading(current);

      await tester.pumpWidget(_wrapScreen(
        controlProvider: controlProvider,
        authProvider: _FakeAuthProvider(adminUser),
        dashboardProvider: dashProvider,
      ));
      await tester.pump();

      await controlProvider.sendPumpCommand('ON');
      now = now.add(const Duration(seconds: 4));
      current = _reading(id: 41, timestamp: now, pumpState: true);

      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();

      expect(find.text('Command Confirmed'), findsNothing);
      expect(find.text('Pump ON Seen in Live Readings'), findsOneWidget);
      expect(find.textContaining('has not acknowledged'), findsOneWidget);
      expect(dashProvider.fetchCount, greaterThanOrEqualTo(1));

      controlProvider.dispose();
    });

    testWidgets('confirmed state shows distinct green confirmation card and triggers dashboard refresh',
        (tester) async {
      var now = DateTime.now();
      var current = _reading(id: 40, timestamp: now, pumpState: false);
      final dashProvider = _FakeDashboardProvider(current);

      final controlProvider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 4),
        fetchLatestReadingFn: () async => current,
        fetchRecentCommandsFn: () async => [
          PumpCommand.fromJson({
            'id': 4, 'command': 'ON', 'status': 'executed',
            'ack_mismatch': false, 'ack_status': 'relay_confirmed',
            'acked_at': '2026-12-20T12:00:00', 'executed_pump_status': 1,
          }),
        ],
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(milliseconds: 20),
        commandTimeout: const Duration(seconds: 2),
        cooldownDuration: Duration.zero,
      );
      controlProvider.setCanControl(true);
      controlProvider.updateFromReading(current);

      await tester.pumpWidget(_wrapScreen(
        controlProvider: controlProvider,
        authProvider: _FakeAuthProvider(adminUser),
        dashboardProvider: dashProvider,
      ));
      await tester.pump();

      await controlProvider.sendPumpCommand('ON');
      now = now.add(const Duration(seconds: 4));
      current = _reading(id: 41, timestamp: now, pumpState: true);

      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();

      expect(find.text('Command Confirmed'), findsOneWidget);
      expect(find.textContaining('acknowledged by the ESP32'), findsOneWidget);
      expect(dashProvider.fetchCount, greaterThanOrEqualTo(1));

      controlProvider.dispose();
    });

    testWidgets('failed state shows exact error with Retry and Dismiss buttons',
        (tester) async {
      final now = DateTime.now();
      final reading = _reading(id: 50, timestamp: now);
      final controlProvider = ControlProvider(
        sendCommandFn: (_) async =>
            throw Exception('HTTP 500: Internal Server Error'),
        fetchLatestReadingFn: () async => reading,
        fetchAlertsFn: () async => [],
        now: () => now,
        cooldownDuration: Duration.zero,
      );
      controlProvider.setCanControl(true);
      controlProvider.updateFromReading(reading);

      await tester.pumpWidget(_wrapScreen(
        controlProvider: controlProvider,
        authProvider: _FakeAuthProvider(adminUser),
        dashboardProvider: _FakeDashboardProvider(reading),
      ));
      await tester.pump();

      await controlProvider.sendPumpCommand('ON');
      await tester.pump();

      expect(find.text('Command Failed'), findsOneWidget);
      expect(find.text('HTTP 500: Internal Server Error'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Dismiss'), findsOneWidget);

      await tester.ensureVisible(find.text('Dismiss'));
      await tester.tap(find.text('Dismiss'));
      await tester.pump();

      expect(controlProvider.commandState, equals(CommandState.idle));
      expect(find.text('Command Failed'), findsNothing);

      controlProvider.dispose();
    });

    testWidgets('timedOut state shows honest message with Retry and Dismiss buttons',
        (tester) async {
      final now = DateTime.now();
      final reading = _reading(id: 60, timestamp: now, pumpState: false);
      final controlProvider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 6),
        fetchLatestReadingFn: () async => reading,
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(milliseconds: 20),
        commandTimeout: const Duration(milliseconds: 50),
        cooldownDuration: Duration.zero,
      );
      controlProvider.setCanControl(true);
      controlProvider.updateFromReading(reading);

      await tester.pumpWidget(_wrapScreen(
        controlProvider: controlProvider,
        authProvider: _FakeAuthProvider(adminUser),
        dashboardProvider: _FakeDashboardProvider(reading),
      ));
      await tester.pump();

      await controlProvider.sendPumpCommand('ON');
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pump();

      expect(find.text('No Hardware Confirmation'), findsOneWidget);
      expect(find.text(ControlProvider.timeoutMessage), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Dismiss'), findsOneWidget);

      controlProvider.dispose();
    });
  });
}
