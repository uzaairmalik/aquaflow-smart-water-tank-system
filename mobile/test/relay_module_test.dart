// Tests for the completed relay (pump control) module:
// - CommandStatusAwareConfirmer (telemetry + GET /commands acknowledgement)
// - re-entry guard during the pre-send alert refresh
// - timed-out commands no longer reported as "Pending"
// - tolerant BackendAlert parsing used by the trip-alert ON guard
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:aquaflow_mobile/models/backend_alert.dart';
import 'package:aquaflow_mobile/models/pump_command.dart';
import 'package:aquaflow_mobile/models/sensor_reading.dart';
import 'package:aquaflow_mobile/providers/control_provider.dart';

SensorReading _reading({
  required int id,
  required DateTime timestamp,
  bool pumpState = false,
  double level = 50.0,
}) {
  return SensorReading(
    id: id,
    timestamp: timestamp,
    waterLevelPercent: level,
    tdsPpm: 250.0,
    turbidityNtu: 2.0,
    pumpState: pumpState,
    qualityScore: 90,
    temperatureCelsius: 25.0,
  );
}

/// Row shape of the live GET /commands. [ackedPump] is the pump state the ESP32
/// reported when acknowledging; null means it never acknowledged.
PumpCommand _cmd(int id, String command, String status,
    {String? reason, int? ackedPump}) {
  return PumpCommand.fromJson({
    'id': id,
    'command': command,
    'status': status,
    'source': 'api',
    'emergency': 0,
    'response_time_ms': 0,
    'timestamp': '2026-12-14T19:26:02',
    'ack_mismatch':
        ackedPump != null && ackedPump != (command == 'ON' ? 1 : 0),
    'ack_status': ackedPump == null ? 'relay_not_confirmed' : 'relay_confirmed',
    'acked_at': ackedPump == null ? null : '2026-12-14T19:26:09',
    'executed_pump_status': ackedPump,
    if (reason != null) 'rejection_reason': reason,
  });
}

ControlProvider _provider({
  required DateTime now,
  required Future<SensorReading> Function() fetchReading,
  required Future<List<PumpCommand>> Function() fetchCommands,
  int commandId = 700,
  Duration timeout = const Duration(seconds: 2),
}) {
  final p = ControlProvider(
    sendCommandFn: (_) async => PumpCommandSendResult(
      commandId: commandId,
      rawStatus: 'accepted',
      status: PumpCommandStatus.accepted,
    ),
    fetchLatestReadingFn: fetchReading,
    fetchRecentCommandsFn: fetchCommands,
    fetchAlertsFn: () async => [],
    now: () => now,
    pollInterval: const Duration(milliseconds: 15),
    commandTimeout: timeout,
    cooldownDuration: Duration.zero,
  );
  p.setCanControl(true);
  return p;
}

void main() {
  group('CommandStatusAwareConfirmer (relay acknowledgement)', () {
    final now = DateTime(2026, 12, 14, 12, 0, 0);

    test('confirms from a relay ACK when telemetry has not changed yet',
        () async {
      final provider = _provider(
        now: now,
        fetchReading: () async => _reading(id: 100, timestamp: now),
        fetchCommands: () async => [
          _cmd(701, 'OFF', 'expired'),
          _cmd(700, 'ON', 'executed', ackedPump: 1),
        ],
      );
      provider.updateFromReading(_reading(id: 100, timestamp: now));

      await provider.sendPumpCommand('ON');
      expect(provider.commandState, CommandState.waiting);
      await Future.delayed(const Duration(milliseconds: 60));

      expect(provider.commandState, CommandState.confirmed);
      expect(provider.currentPumpState, isTrue);
      expect(provider.lastCommand?.relayConfirmed, isTrue);
      expect(provider.lastCommand?.commandId, 700);
      provider.dispose();
    });

    test('reports rejection with the backend reason', () async {
      final provider = _provider(
        now: now,
        fetchReading: () async => _reading(id: 100, timestamp: now),
        fetchCommands: () async =>
            [_cmd(700, 'ON', 'rejected', reason: 'Tank >= 95%')],
      );
      provider.updateFromReading(_reading(id: 100, timestamp: now));

      await provider.sendPumpCommand('ON');
      await Future.delayed(const Duration(milliseconds: 60));

      expect(provider.commandState, CommandState.rejected);
      expect(provider.rejectionReason, 'Tank >= 95%');
      expect(provider.lastCommand?.status, PumpCommandStatus.rejected);
      expect(provider.currentPumpState, isFalse);
      provider.dispose();
    });

    test('"expired" is not terminal: the existing timeout decides, and the '
        'last command is no longer shown as pending', () async {
      final provider = _provider(
        now: now,
        fetchReading: () async => _reading(id: 100, timestamp: now),
        fetchCommands: () async => [_cmd(700, 'ON', 'expired')],
        timeout: const Duration(milliseconds: 90),
      );
      provider.updateFromReading(_reading(id: 100, timestamp: now));

      await provider.sendPumpCommand('ON');
      await Future.delayed(const Duration(milliseconds: 40));
      expect(provider.commandState, CommandState.waiting);

      await Future.delayed(const Duration(milliseconds: 100));
      expect(provider.commandState, CommandState.timedOut);
      expect(provider.errorMessage, ControlProvider.timeoutMessage);
      expect(provider.lastCommand?.status, PumpCommandStatus.expired);
      expect(provider.lastCommand?.relayConfirmed, isFalse);
      provider.dispose();
    });

    test('"executed" without an ACK never confirms', () async {
      final provider = _provider(
        now: now,
        fetchReading: () async => _reading(id: 100, timestamp: now),
        fetchCommands: () async => [_cmd(700, 'ON', 'executed')],
        timeout: const Duration(milliseconds: 90),
      );
      provider.updateFromReading(_reading(id: 100, timestamp: now));

      await provider.sendPumpCommand('ON');
      await Future.delayed(const Duration(milliseconds: 130));

      expect(provider.commandState, CommandState.timedOut);
      expect(provider.lastCommand?.relayConfirmed, isFalse);
      provider.dispose();
    });

    test('an ACK reporting the other pump state is not a confirmation',
        () async {
      final provider = _provider(
        now: now,
        fetchReading: () async => _reading(id: 100, timestamp: now),
        fetchCommands: () async =>
            [_cmd(700, 'ON', 'executed', ackedPump: 0)],
      );
      provider.updateFromReading(_reading(id: 100, timestamp: now));

      await provider.sendPumpCommand('ON');
      await Future.delayed(const Duration(milliseconds: 60));

      expect(provider.commandState, CommandState.rejected);
      expect(provider.rejectionReason, contains('pump is not ON'));
      provider.dispose();
    });

    test('a late ACK upgrades an observed change to confirmed', () async {
      var reading = _reading(id: 100, timestamp: now);
      var row = _cmd(700, 'ON', 'accepted');
      final provider = _provider(
        now: now,
        fetchReading: () async => reading,
        fetchCommands: () async => [row],
      );
      provider.updateFromReading(reading);

      await provider.sendPumpCommand('ON');
      reading = _reading(id: 101, timestamp: now, pumpState: true);
      await Future.delayed(const Duration(milliseconds: 60));
      expect(provider.commandState, CommandState.observed);
      expect(provider.isBusy, isFalse);
      expect(provider.lastCommand?.relayConfirmed, isFalse);

      row = _cmd(700, 'ON', 'executed', ackedPump: 1);
      await Future.delayed(const Duration(milliseconds: 60));
      expect(provider.commandState, CommandState.confirmed);
      expect(provider.lastCommand?.relayConfirmed, isTrue);
      provider.dispose();
    });

    test('an observed change without an ACK stays observed after the timeout',
        () async {
      var reading = _reading(id: 100, timestamp: now);
      final provider = _provider(
        now: now,
        fetchReading: () async => reading,
        fetchCommands: () async => [_cmd(700, 'ON', 'expired')],
        timeout: const Duration(milliseconds: 90),
      );
      provider.updateFromReading(reading);

      await provider.sendPumpCommand('ON');
      reading = _reading(id: 101, timestamp: now, pumpState: true);
      await Future.delayed(const Duration(milliseconds: 160));

      expect(provider.commandState, CommandState.observed);
      provider.dispose();
    });

    test('pump already in the requested state proves nothing', () async {
      var id = 100;
      final provider = _provider(
        now: now,
        fetchReading: () async => _reading(id: ++id, timestamp: now),
        fetchCommands: () async => [_cmd(700, 'OFF', 'accepted')],
        timeout: const Duration(milliseconds: 90),
      );
      provider.updateFromReading(_reading(id: 100, timestamp: now));

      await provider.sendPumpCommand('OFF'); // the pump already reads OFF
      await Future.delayed(const Duration(milliseconds: 130));

      expect(provider.commandState, CommandState.timedOut);
      expect(provider.errorMessage, contains('already read OFF'));
      provider.dispose();
    });

    test('ESP32 offline and no reading loaded yet: an old reading never '
        'counts as the result', () async {
      final provider = _provider(
        now: now,
        fetchReading: () async => _reading(
            id: 30688, timestamp: now.subtract(const Duration(days: 3))),
        fetchCommands: () async => [_cmd(700, 'OFF', 'accepted')],
        timeout: const Duration(milliseconds: 90),
      );

      await provider.sendPumpCommand('OFF');
      await Future.delayed(const Duration(milliseconds: 130));

      expect(provider.commandState, CommandState.timedOut);
      expect(provider.confirmedSequence, 0);
      provider.dispose();
    });

    test('a change that happened before the command is not credited to it',
        () async {
      var reading = _reading(
          id: 100, timestamp: now.subtract(const Duration(seconds: 40)));
      final provider = _provider(
        now: now,
        fetchReading: () async => reading,
        fetchCommands: () async => [_cmd(700, 'ON', 'accepted')],
        timeout: const Duration(milliseconds: 150),
      );
      provider.updateFromReading(reading);

      await provider.sendPumpCommand('ON');
      // Auto-control had already switched the pump 20 s before the tap.
      reading = _reading(
          id: 101,
          timestamp: now.subtract(const Duration(seconds: 20)),
          pumpState: true);
      await Future.delayed(const Duration(milliseconds: 50));
      reading = _reading(id: 102, timestamp: now, pumpState: true);
      await Future.delayed(const Duration(milliseconds: 150));

      expect(provider.commandState, CommandState.timedOut);
      provider.dispose();
    });

    test('ignores other commands and commands with a mismatched type', () async {
      final provider = _provider(
        now: now,
        fetchReading: () async => _reading(id: 100, timestamp: now),
        fetchCommands: () async => [
          _cmd(699, 'ON', 'executed', ackedPump: 1), // different id
          _cmd(700, 'OFF', 'executed', ackedPump: 0), // same id, wrong command
        ],
        timeout: const Duration(milliseconds: 80),
      );
      provider.updateFromReading(_reading(id: 100, timestamp: now));

      await provider.sendPumpCommand('ON');
      await Future.delayed(const Duration(milliseconds: 120));

      expect(provider.commandState, CommandState.timedOut);
      provider.dispose();
    });

    test('GET /commands failure still lets readings show the change', () async {
      var reading = _reading(id: 100, timestamp: now);
      final provider = _provider(
        now: now,
        fetchReading: () async => reading,
        fetchCommands: () async => throw Exception('HTTP 500'),
      );
      provider.updateFromReading(reading);

      await provider.sendPumpCommand('ON');
      reading = _reading(id: 101, timestamp: now, pumpState: true);
      await Future.delayed(const Duration(milliseconds: 60));

      expect(provider.commandState, CommandState.observed);
      provider.dispose();
    });

    test('no command id from POST -> telemetry-only behaviour', () async {
      var commandsFetched = 0;
      final provider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(),
        fetchLatestReadingFn: () async => _reading(id: 100, timestamp: now),
        fetchRecentCommandsFn: () async {
          commandsFetched++;
          return [_cmd(700, 'ON', 'executed', ackedPump: 1)];
        },
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(milliseconds: 15),
        commandTimeout: const Duration(milliseconds: 80),
        cooldownDuration: Duration.zero,
      );
      provider.setCanControl(true);
      provider.updateFromReading(_reading(id: 100, timestamp: now));

      await provider.sendPumpCommand('ON');
      await Future.delayed(const Duration(milliseconds: 120));

      expect(commandsFetched, 0);
      expect(provider.commandState, CommandState.timedOut);
      provider.dispose();
    });
  });

  group('Relay send guards', () {
    test('double tap during the pre-send alert refresh sends only one POST',
        () async {
      final now = DateTime(2026, 12, 14, 12, 0, 0);
      final alertsGate = Completer<List<BackendAlert>>();
      var posts = 0;

      final provider = ControlProvider(
        sendCommandFn: (_) async {
          posts++;
          return const PumpCommandSendResult(commandId: 1);
        },
        fetchLatestReadingFn: () async => _reading(id: 100, timestamp: now),
        fetchAlertsFn: () => alertsGate.future,
        now: () => now,
        pollInterval: const Duration(milliseconds: 15),
        commandTimeout: const Duration(seconds: 2),
        cooldownDuration: Duration.zero,
      );
      provider.setCanControl(true);
      provider.updateFromReading(_reading(id: 100, timestamp: now));

      final first = provider.sendPumpCommand('ON');
      final second = provider.sendPumpCommand('ON'); // tapped again while idle
      alertsGate.complete(const []);
      await Future.wait([first, second]);

      expect(posts, 1);
      expect(provider.commandState, CommandState.waiting);
      provider.dispose();
    });
  });

  group('BackendAlert tolerant parsing', () {
    test('accepts string / bool encodings without throwing', () {
      final a = BackendAlert.fromJson({
        'id': '42',
        'alert_type': 'DRY_RUN',
        'resolved': false,
        'is_read': '1',
        'reading_id': '30132',
        'tds': '280.5',
        'turbidity': 1,
        'water_level': '55',
        'temperature': null,
        'timestamp': '2026-12-14T19:36:01',
      });
      expect(a.id, 42);
      expect(a.resolved, 0);
      expect(a.isRead, 1);
      expect(a.readingId, 30132);
      expect(a.tds, 280.5);
      expect(a.turbidity, 1.0);
      expect(a.waterLevel, 55.0);
      expect(a.temperature, 0.0);
    });

    test('well-typed payload parses exactly as before', () {
      final a = BackendAlert.fromJson({
        'id': 7,
        'alert_type': 'OVERFLOW',
        'message': 'Tank overflow',
        'severity': 'critical',
        'reading_id': 9,
        'is_read': 0,
        'resolved': 1,
        'tds': 250.0,
        'turbidity': 2.5,
        'water_level': 96.0,
        'temperature': 24.0,
        'timestamp': 't',
      });
      expect(a.toJson(), {
        'id': 7,
        'alert_type': 'OVERFLOW',
        'message': 'Tank overflow',
        'severity': 'critical',
        'reading_id': 9,
        'is_read': 0,
        'resolved': 1,
        'tds': 250.0,
        'turbidity': 2.5,
        'water_level': 96.0,
        'temperature': 24.0,
        'timestamp': 't',
      });
    });
  });

  test('resetForLogout clears the previous user\'s command state', () async {
    final now = DateTime(2026, 12, 14, 12, 0, 0);
    final reading = _reading(id: 100, timestamp: now);
    final provider = _provider(
      now: now,
      fetchReading: () async => reading,
      fetchCommands: () async => const [],
    );
    provider.updateFromReading(reading);

    await provider.sendPumpCommand('ON');
    expect(provider.commandState, CommandState.waiting);
    expect(provider.lastCommand, isNotNull);
    expect(provider.canControl, isTrue);

    provider.resetForLogout();

    expect(provider.commandState, CommandState.idle);
    expect(provider.lastCommand, isNull);
    expect(provider.activeCommandId, isNull);
    expect(provider.pendingCommand, isNull);
    expect(provider.canControl, isFalse);
    expect(provider.isBusy, isFalse);
    // Live telemetry is kept: it is not user-specific.
    expect(provider.latestReading?.id, 100);
    provider.dispose();
  });
}
