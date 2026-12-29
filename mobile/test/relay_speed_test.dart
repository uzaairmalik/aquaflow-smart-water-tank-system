// Confirmation-speed behaviour (v2.0.1): parallel checks, instant update
// from Home-screen readings, alert prefetch, 2 s poll interval.
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:aquaflow_mobile/config/app_constants.dart';
import 'package:aquaflow_mobile/models/backend_alert.dart';
import 'package:aquaflow_mobile/models/pump_command.dart';
import 'package:aquaflow_mobile/models/sensor_reading.dart';
import 'package:aquaflow_mobile/providers/control_provider.dart';

SensorReading _r(int id, DateTime ts, {bool pump = false}) => SensorReading(
      id: id,
      timestamp: ts,
      waterLevelPercent: 50,
      tdsPpm: 250,
      turbidityNtu: 1,
      pumpState: pump,
      qualityScore: 90,
    );

void main() {
  test('poll interval is 2 s and pump auto-off is 85%', () {
    expect(AquaFlowConstants.commandPollSec, 2);
    expect(AquaFlowConstants.pumpAutoOffLevel, 85.0);
    expect(AquaFlowConstants.pumpAutoOnLevel, 20.0);
  });

  test('telemetry and command-status lookups run in parallel', () async {
    const delay = Duration(milliseconds: 300);
    final now = DateTime.now();
    final confirmer = CommandStatusAwareConfirmer(
      telemetry: ReadingPoller(fetchLatestReading: () async {
        await Future<void>.delayed(delay);
        return _r(100, now); // still OFF -> pending
      }),
      fetchRecentCommands: () async {
        await Future<void>.delayed(delay);
        return const <PumpCommand>[];
      },
    );

    final sw = Stopwatch()..start();
    final result = await confirmer.check(command: 'ON', idAtSend: 100, activeCommandId: 5);
    sw.stop();

    expect(result.outcome, ConfirmationOutcome.pending);
    // Sequential would take >= 600 ms.
    expect(sw.elapsedMilliseconds, lessThan(550));
  });

  test('a pump change in the Home refresh is observed instantly, not confirmed', () async {
    final now = DateTime.now();
    var reading = _r(100, now);
    var polls = 0;
    final provider = ControlProvider(
      sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 9),
      fetchLatestReadingFn: () async {
        polls++;
        return reading;
      },
      fetchAlertsFn: () async => [],
      now: () => now,
      pollInterval: const Duration(hours: 1), // poll never fires in this test
      cooldownDuration: Duration.zero,
    );
    provider.setCanControl(true);
    provider.updateFromReading(reading);

    await provider.sendPumpCommand('ON');
    expect(provider.commandState, CommandState.waiting);

    // An OLDER/same reading or the wrong state does not count.
    provider.updateFromReading(_r(100, now, pump: true));
    expect(provider.commandState, CommandState.waiting);
    provider.updateFromReading(_r(101, now, pump: false));
    expect(provider.commandState, CommandState.waiting);

    // Newer reading with the requested state -> observed immediately.
    reading = _r(102, now, pump: true);
    provider.updateFromReading(reading);
    expect(provider.commandState, CommandState.observed);
    expect(provider.currentPumpState, isTrue);
    expect(provider.lastCommand?.relayConfirmed, isFalse);
    expect(polls, 0);
    provider.dispose();
  });

  test('alerts prefetched when the dialog opens are reused (no extra wait)', () async {
    final now = DateTime.now();
    var alertCalls = 0;
    var posts = 0;
    final provider = ControlProvider(
      sendCommandFn: (_) async {
        posts++;
        return const PumpCommandSendResult(commandId: 1);
      },
      fetchLatestReadingFn: () async => _r(100, now),
      fetchAlertsFn: () async {
        alertCalls++;
        return const <BackendAlert>[];
      },
      now: () => now,
      pollInterval: const Duration(hours: 1),
    );
    provider.setCanControl(true);
    provider.updateFromReading(_r(100, now));

    provider.prefetchSafetyChecks();
    await Future<void>.delayed(Duration.zero);
    await provider.sendPumpCommand('ON');

    expect(alertCalls, 1);
    expect(posts, 1);
    provider.dispose();
  });

  test('a prefetch still in flight is joined, not repeated', () async {
    final now = DateTime.now();
    final gate = Completer<List<BackendAlert>>();
    var alertCalls = 0;
    final provider = ControlProvider(
      sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 1),
      fetchLatestReadingFn: () async => _r(100, now),
      fetchAlertsFn: () {
        alertCalls++;
        return gate.future;
      },
      now: () => now,
      pollInterval: const Duration(hours: 1),
    );
    provider.setCanControl(true);
    provider.updateFromReading(_r(100, now));

    provider.prefetchSafetyChecks();
    final send = provider.sendPumpCommand('ON');
    gate.complete(const []);
    await send;

    expect(alertCalls, 1);
    expect(provider.commandState, CommandState.waiting);
    provider.dispose();
  });

  test('stale alerts (> 30 s) are re-fetched before Turn ON', () async {
    var now = DateTime.now();
    var alertCalls = 0;
    final provider = ControlProvider(
      sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 1),
      fetchLatestReadingFn: () async => _r(100, now),
      fetchAlertsFn: () async {
        alertCalls++;
        return const <BackendAlert>[];
      },
      now: () => now,
      pollInterval: const Duration(hours: 1),
    );
    provider.setCanControl(true);
    provider.updateFromReading(_r(100, now));

    await provider.refreshAlerts();
    now = now.add(const Duration(seconds: 31));
    provider.updateFromReading(_r(101, now)); // keep the device online
    await provider.sendPumpCommand('ON');

    expect(alertCalls, 2);
    provider.dispose();
  });
}
