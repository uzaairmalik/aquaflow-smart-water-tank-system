import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:aquaflow_mobile/config/app_constants.dart';
import 'package:aquaflow_mobile/models/backend_alert.dart';
import 'package:aquaflow_mobile/models/pump_command.dart';
import 'package:aquaflow_mobile/models/sensor_reading.dart';
import 'package:aquaflow_mobile/providers/control_provider.dart';

SensorReading _makeReading({
  required int id,
  required DateTime timestamp,
  double waterLevelPercent = 50.0,
  bool pumpState = false,
}) {
  return SensorReading(
    id: id,
    timestamp: timestamp,
    waterLevelPercent: waterLevelPercent,
    tdsPpm: 250.0,
    turbidityNtu: 2.0,
    pumpState: pumpState,
    qualityScore: 90,
    temperatureCelsius: 25.0,
  );
}

BackendAlert _makeAlert({
  int id = 1,
  required String alertType,
  int resolved = 0,
}) {
  return BackendAlert(
    id: id,
    alertType: alertType,
    message: '$alertType triggered',
    severity: 'critical',
    isRead: 0,
    resolved: resolved,
    tds: 250.0,
    turbidity: 2.0,
    waterLevel: 50.0,
    temperature: 25.0,
    timestamp: DateTime.now().toIso8601String(),
  );
}

class _FakeConfirmer implements CommandConfirmer {
  final Future<ConfirmationResult> Function({
    required String command,
    required int? idAtSend,
    required int? activeCommandId,
  }) onCheck;

  _FakeConfirmer(this.onCheck);

  @override
  Future<ConfirmationResult> check({
    required String command,
    required int? idAtSend,
    required int? activeCommandId,
  }) {
    return onCheck(
      command: command,
      idAtSend: idAtSend,
      activeCommandId: activeCommandId,
    );
  }
}

void main() {
  group('PumpCommand & PumpCommandSendResult parsing', () {
    test('never treats status "accepted" as confirmed', () {
      final cmd = PumpCommand.fromJson({
        'id': 30004,
        'command': 'OFF',
        'status': 'accepted',
        'source': 'api',
        'emergency': 0,
        'response_time_ms': 0,
        'timestamp': '2026-12-06T14:20:14',
      });
      expect(cmd.commandId, equals(30004));
      expect(cmd.command, equals('OFF'));
      expect(cmd.rawStatus, equals('accepted'));
      expect(cmd.status, equals(PumpCommandStatus.accepted));
      expect(cmd.relayConfirmed, isFalse);
      expect(cmd.source, equals('api'));
      expect(cmd.emergency, isFalse);
      expect(cmd.responseTimeMs, equals(0));
    });

    test('parses executed, rejected, and expired statuses accurately', () {
      final executed = PumpCommand.fromJson({
        'command_id': 12,
        'command': 'ON',
        'status': 'executed',
        'executed': true,
        'response_time_ms': 4200,
      });
      expect(executed.status, equals(PumpCommandStatus.executed));
      // A bare server status is not proof that the relay switched.
      expect(executed.relayConfirmed, isFalse);
      expect(executed.responseTimeSeconds, equals(4));

      final rejected = PumpCommand.fromJson({
        'id': 13,
        'command': 'ON',
        'status': 'rejected',
        'rejection_reason': 'Tank >= 95%',
      });
      expect(rejected.status, equals(PumpCommandStatus.rejected));
      expect(rejected.relayConfirmed, isFalse);
      expect(rejected.rejectionReason, equals('Tank >= 95%'));

      final expired = PumpCommand.fromJson({
        'id': 14,
        'command': 'ON',
        'status': 'expired',
      });
      expect(expired.status, equals(PumpCommandStatus.expired));
      expect(expired.relayConfirmed, isFalse);
    });

    test('PumpCommandSendResult tolerates JSON, plain text, and empty bodies', () {
      final jsonRes = PumpCommandSendResult.fromResponseBody(
        '{"id": 42, "status": "accepted", "message": "Queued"}',
      );
      expect(jsonRes.commandId, equals(42));
      expect(jsonRes.status, equals(PumpCommandStatus.accepted));
      expect(jsonRes.message, equals('Queued'));

      final altId = PumpCommandSendResult.fromResponseBody(
        '{"command_id": 99}',
      );
      expect(altId.commandId, equals(99));

      final empty = PumpCommandSendResult.fromResponseBody('');
      expect(empty.commandId, isNull);
      expect(empty.status, equals(PumpCommandStatus.unknown));

      final plain = PumpCommandSendResult.fromResponseBody('OK');
      expect(plain.commandId, isNull);
      expect(plain.message, equals('OK'));
    });
  });

  group('ControlProvider Tests', () {
    test('Initial state is checking/idle and setCurrentPumpState works', () {
      final provider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(),
        fetchLatestReadingFn: () async =>
            _makeReading(id: 1, timestamp: DateTime.now()),
        fetchAlertsFn: () async => [],
      );
      expect(provider.currentPumpState, isFalse);
      expect(provider.lastCommand, isNull);
      expect(provider.commandState, equals(CommandState.idle));
      expect(provider.deviceStatus, equals(DeviceOnlineStatus.checking));
      expect(provider.canControl, isFalse);
      expect(provider.errorMessage, isNull);
      expect(provider.pollSeconds, equals(0));

      int notifications = 0;
      provider.addListener(() => notifications++);
      provider.setCurrentPumpState(true);
      expect(provider.currentPumpState, isTrue);
      expect(notifications, equals(1));
      provider.dispose();
    });

    test('a pump change in a newer reading is observed, NOT confirmed', () async {
      var now = DateTime(2026, 12, 14, 12, 0, 0);
      var readingToReturn = _makeReading(
        id: 100,
        timestamp: now.subtract(const Duration(seconds: 5)),
        pumpState: false,
      );

      final provider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(
          commandId: 501,
          rawStatus: 'accepted',
          status: PumpCommandStatus.accepted,
        ),
        fetchLatestReadingFn: () async => readingToReturn,
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(milliseconds: 20),
        commandTimeout: const Duration(seconds: 2),
        cooldownDuration: const Duration(milliseconds: 50),
      );

      provider.setCanControl(true);
      provider.updateFromReading(readingToReturn);
      expect(provider.deviceStatus, equals(DeviceOnlineStatus.online));

      int notifyCount = 0;
      provider.addListener(() => notifyCount++);

      await provider.sendPumpCommand('ON');
      expect(provider.commandState, equals(CommandState.waiting));
      expect(provider.activeCommandId, equals(501));

      // Newer reading arrives with pumpState == true
      now = now.add(const Duration(seconds: 4));
      readingToReturn = _makeReading(
        id: 101,
        timestamp: now,
        pumpState: true,
      );

      await Future.delayed(const Duration(milliseconds: 50));

      expect(provider.commandState, equals(CommandState.observed));
      expect(provider.currentPumpState, isTrue);
      expect(provider.confirmedSequence, equals(1));
      expect(provider.lastCommand?.relayConfirmed, isFalse);
      expect(provider.lastCommand?.commandId, equals(501));
      expect(provider.confirmedElapsedSeconds, greaterThanOrEqualTo(4));
      // Verify no double-notify burst on confirmation
      expect(notifyCount, lessThanOrEqualTo(5));
      provider.dispose();
    });

    test('does NOT confirm on a newer reading with the opposite pump state', () async {
      final now = DateTime(2026, 12, 14, 12, 0, 0);
      var pollCount = 0;

      final provider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 10),
        fetchLatestReadingFn: () async {
          pollCount++;
          return _makeReading(
            id: 100 + pollCount,
            timestamp: now,
            pumpState: false, // Opposite of ON!
          );
        },
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(milliseconds: 15),
        commandTimeout: const Duration(milliseconds: 80),
        cooldownDuration: Duration.zero,
      );

      provider.setCanControl(true);
      provider.updateFromReading(
        _makeReading(id: 100, timestamp: now, pumpState: false),
      );

      await provider.sendPumpCommand('ON');
      await Future.delayed(const Duration(milliseconds: 120));

      expect(pollCount, greaterThan(0));
      expect(provider.commandState, equals(CommandState.timedOut));
      expect(provider.currentPumpState, isFalse);
      provider.dispose();
    });

    test('does NOT confirm on a stale reading with the same id', () async {
      final now = DateTime(2026, 12, 14, 12, 0, 0);
      final staleMatchingReading = _makeReading(
        id: 100, // Same id as idAtSend!
        timestamp: now,
        pumpState: true,
      );

      final provider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 11),
        fetchLatestReadingFn: () async => staleMatchingReading,
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(milliseconds: 15),
        commandTimeout: const Duration(milliseconds: 70),
        cooldownDuration: Duration.zero,
      );

      provider.setCanControl(true);
      provider.updateFromReading(staleMatchingReading);

      await provider.sendPumpCommand('ON');
      await Future.delayed(const Duration(milliseconds: 110));

      expect(provider.commandState, equals(CommandState.timedOut));
      provider.dispose();
    });

    test('times out with honest message (default timeout is 60s)', () async {
      expect(AquaFlowConstants.commandTimeoutSec, equals(60));
      final now = DateTime(2026, 12, 14, 12, 0, 0);

      final provider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(),
        fetchLatestReadingFn: () async =>
            _makeReading(id: 100, timestamp: now, pumpState: false),
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(milliseconds: 20),
        commandTimeout: const Duration(milliseconds: 60),
        cooldownDuration: Duration.zero,
      );

      provider.setCanControl(true);
      provider.updateFromReading(
        _makeReading(id: 100, timestamp: now, pumpState: false),
      );

      await provider.sendPumpCommand('ON');
      await Future.delayed(const Duration(milliseconds: 100));

      expect(provider.commandState, equals(CommandState.timedOut));
      expect(provider.errorMessage, equals(ControlProvider.timeoutMessage));
      expect(provider.errorMessage, contains('No relay acknowledgement and no pump state change observed'));
      provider.dispose();
    });

    test('POST failure enters CommandState.failed with real error and NO simulation', () async {
      final now = DateTime(2026, 12, 14, 12, 0, 0);

      final provider = ControlProvider(
        sendCommandFn: (_) async =>
            throw Exception('HTTP 503: Service Unavailable'),
        fetchLatestReadingFn: () async =>
            _makeReading(id: 100, timestamp: now, pumpState: false),
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(milliseconds: 20),
        commandTimeout: const Duration(milliseconds: 100),
        cooldownDuration: Duration.zero,
      );

      provider.setCanControl(true);
      provider.updateFromReading(
        _makeReading(id: 100, timestamp: now, pumpState: false),
      );

      await provider.sendPumpCommand('ON');

      expect(provider.commandState, equals(CommandState.failed));
      expect(provider.errorMessage, contains('HTTP 503'));
      expect(provider.errorMessage!.toLowerCase(), isNot(contains('simulated')));
      expect(provider.currentPumpState, isFalse);
      provider.dispose();
    });

    test('double-tap is ignored while sending or waiting', () async {
      final now = DateTime(2026, 12, 14, 12, 0, 0);
      final completer = Completer<PumpCommandSendResult>();
      var postCalls = 0;

      final provider = ControlProvider(
        sendCommandFn: (_) {
          postCalls++;
          return completer.future;
        },
        fetchLatestReadingFn: () async =>
            _makeReading(id: 100, timestamp: now, pumpState: false),
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(milliseconds: 50),
        commandTimeout: const Duration(seconds: 5),
        cooldownDuration: Duration.zero,
      );

      provider.setCanControl(true);
      provider.updateFromReading(
        _makeReading(id: 100, timestamp: now, pumpState: false),
      );

      final first = provider.sendPumpCommand('ON');
      // Wait microtask so state enters sending
      await Future.delayed(const Duration(milliseconds: 5));
      expect(provider.commandState, equals(CommandState.sending));

      // Second tap during sending -> ignored
      await provider.sendPumpCommand('OFF');
      expect(postCalls, equals(1));

      completer.complete(const PumpCommandSendResult(commandId: 1));
      await first;
      expect(provider.commandState, equals(CommandState.waiting));

      // Third tap during waiting -> ignored
      await provider.sendPumpCommand('OFF');
      expect(postCalls, equals(1));

      provider.dispose();
    });

    test('2-second cooldown blocks immediate re-send and clears after duration', () async {
      expect(AquaFlowConstants.commandCooldownSec, equals(2));
      var now = DateTime(2026, 12, 14, 12, 0, 0);
      var postCalls = 0;

      final provider = ControlProvider(
        sendCommandFn: (_) async {
          postCalls++;
          throw Exception('HTTP 500: Error');
        },
        fetchLatestReadingFn: () async =>
            _makeReading(id: 100, timestamp: now, pumpState: false),
        fetchAlertsFn: () async => [],
        now: () => now,
        cooldownDuration: const Duration(milliseconds: 60),
      );

      provider.setCanControl(true);
      provider.updateFromReading(
        _makeReading(id: 100, timestamp: now, pumpState: false),
      );

      await provider.sendPumpCommand('ON');
      expect(postCalls, equals(1));
      expect(provider.isInCooldown, isTrue);

      // Immediate retry without reset -> ignored during cooldown
      await provider.sendPumpCommand('ON');
      expect(postCalls, equals(1));

      // Advance clock past cooldown
      now = now.add(const Duration(milliseconds: 80));
      await Future.delayed(const Duration(milliseconds: 80));
      expect(provider.isInCooldown, isFalse);

      await provider.sendPumpCommand('ON');
      expect(postCalls, equals(2));
      provider.dispose();
    });

    test('ON is blocked when tank level >= 85% (backend auto-off), allowed below', () async {
      final now = DateTime(2026, 12, 14, 12, 0, 0);
      var postCalls = 0;
      var level = 85.0;

      final provider = ControlProvider(
        sendCommandFn: (_) async {
          postCalls++;
          return const PumpCommandSendResult();
        },
        fetchLatestReadingFn: () async =>
            _makeReading(id: 100, timestamp: now, waterLevelPercent: level),
        fetchAlertsFn: () async => [],
        now: () => now,
        cooldownDuration: Duration.zero,
      );

      expect(AquaFlowConstants.pumpAutoOffLevel, 85.0);
      provider.setCanControl(true);
      provider.updateFromReading(
        _makeReading(id: 100, timestamp: now, waterLevelPercent: level),
      );

      expect(provider.isOnBlocked, isTrue);
      expect(provider.onBlockReason, contains('85%'));

      await provider.sendPumpCommand('ON');
      expect(postCalls, equals(0));
      expect(provider.commandState, equals(CommandState.blocked));
      expect(provider.blockReason, contains('(>= 85%)'));

      // Just below the limit -> allowed
      provider.resetCommandState();
      level = 84.0;
      provider.updateFromReading(
        _makeReading(id: 101, timestamp: now, waterLevelPercent: level),
      );
      expect(provider.isOnBlocked, isFalse);
      provider.dispose();
    });

    test('ON is blocked on active DRY_RUN or OVERFLOW alert; alert fetch error does not block', () async {
      final now = DateTime(2026, 12, 14, 12, 0, 0);
      var postCalls = 0;
      List<BackendAlert> alerts = [_makeAlert(alertType: 'DRY_RUN')];
      var throwOnAlerts = false;

      final provider = ControlProvider(
        sendCommandFn: (_) async {
          postCalls++;
          return const PumpCommandSendResult();
        },
        fetchLatestReadingFn: () async =>
            _makeReading(id: 100, timestamp: now, waterLevelPercent: 50.0),
        fetchAlertsFn: () async {
          if (throwOnAlerts) throw Exception('network error');
          return alerts;
        },
        now: () => now,
        cooldownDuration: Duration.zero,
      );

      provider.setCanControl(true);
      provider.updateFromReading(
        _makeReading(id: 100, timestamp: now, waterLevelPercent: 50.0),
      );

      await provider.sendPumpCommand('ON');
      expect(postCalls, equals(0));
      expect(provider.commandState, equals(CommandState.blocked));
      expect(provider.blockReason, contains('Dry-run trip'));

      // Overflow alert also blocks
      provider.resetCommandState();
      alerts = [_makeAlert(id: 2, alertType: 'OVERFLOW')];
      await provider.sendPumpCommand('ON');
      expect(postCalls, equals(0));
      expect(provider.commandState, equals(CommandState.blocked));
      expect(provider.blockReason, contains('Overflow trip'));

      // Resolved alert + failing alert fetch -> does NOT block
      provider.resetCommandState();
      alerts = [_makeAlert(id: 3, alertType: 'DRY_RUN', resolved: 1)];
      await provider.refreshAlerts();
      throwOnAlerts = true;
      await provider.sendPumpCommand('ON');
      expect(postCalls, equals(1));
      expect(provider.commandState, equals(CommandState.waiting));
      provider.dispose();
    });

    test('ON is blocked when offline; OFF is allowed when offline and enters queuedOffline', () async {
      final now = DateTime(2026, 12, 14, 12, 0, 0);
      final oldReading = _makeReading(
        id: 11221,
        timestamp: DateTime(2026, 10, 8, 7, 50, 46),
        waterLevelPercent: 45.0,
        pumpState: true,
      );
      var postCalls = 0;

      final provider = ControlProvider(
        sendCommandFn: (_) async {
          postCalls++;
          return const PumpCommandSendResult(commandId: 77);
        },
        fetchLatestReadingFn: () async => oldReading,
        fetchAlertsFn: () async => [],
        now: () => now,
        pollInterval: const Duration(milliseconds: 20),
        commandTimeout: const Duration(milliseconds: 70),
        cooldownDuration: Duration.zero,
      );

      provider.setCanControl(true);
      provider.updateFromReading(oldReading);
      expect(provider.deviceStatus, equals(DeviceOnlineStatus.offline));

      // ON blocked
      await provider.sendPumpCommand('ON');
      expect(postCalls, equals(0));
      expect(provider.commandState, equals(CommandState.blocked));

      // OFF allowed -> queuedOffline
      provider.resetCommandState();
      await provider.sendPumpCommand('OFF');
      expect(postCalls, equals(1));
      expect(provider.commandState, equals(CommandState.queuedOffline));

      // Still watches until timeout
      await Future.delayed(const Duration(milliseconds: 110));
      expect(provider.commandState, equals(CommandState.timedOut));
      provider.dispose();
    });

    test('signed-out (default) users are blocked for both ON and OFF', () async {
      final now = DateTime(2026, 12, 14, 12, 0, 0);
      var postCalls = 0;

      final provider = ControlProvider(
        sendCommandFn: (_) async {
          postCalls++;
          return const PumpCommandSendResult();
        },
        fetchLatestReadingFn: () async => _makeReading(id: 10, timestamp: now),
        fetchAlertsFn: () async => [],
        now: () => now,
        cooldownDuration: Duration.zero,
      );

      provider.updateFromReading(_makeReading(id: 10, timestamp: now));

      // Default (no signed-in user -> canControl == false)
      await provider.sendPumpCommand('ON');
      expect(postCalls, equals(0));
      expect(provider.commandState, equals(CommandState.blocked));

      provider.resetCommandState();
      await provider.sendPumpCommand('OFF');
      expect(postCalls, equals(0));
      expect(provider.commandState, equals(CommandState.blocked));

      // Explicitly signed out
      provider.resetCommandState();
      provider.setCanControl(false);
      await provider.sendPumpCommand('OFF', canControl: false);
      expect(postCalls, equals(0));
      expect(provider.commandState, equals(CommandState.blocked));
      provider.dispose();
    });

    test('legacy mode (timezone unknown): local, UTC and reading-id change', () {
      var now = DateTime.now();
      final provider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(),
        fetchLatestReadingFn: () async => _makeReading(id: 1, timestamp: now),
        fetchAlertsFn: () async => [],
        now: () => now,
        timestampsNormalized: false,
      );

      // 1. Fresh local naive timestamp -> ONLINE
      final localNaive = DateTime(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
        now.second,
      ).subtract(const Duration(seconds: 20));
      provider.updateFromReading(_makeReading(id: 1, timestamp: localNaive));
      expect(provider.deviceStatus, equals(DeviceOnlineStatus.online));

      // 2. Fresh UTC naive timestamp (parsed as local DateTime without Z) -> ONLINE
      final utcNow = now.toUtc();
      final utcNaive = DateTime(
        utcNow.year,
        utcNow.month,
        utcNow.day,
        utcNow.hour,
        utcNow.minute,
        utcNow.second,
      ).subtract(const Duration(seconds: 20));
      final utcProvider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(),
        fetchLatestReadingFn: () async => _makeReading(id: 2, timestamp: utcNaive),
        fetchAlertsFn: () async => [],
        now: () => now,
        timestampsNormalized: false,
      );
      utcProvider.updateFromReading(_makeReading(id: 2, timestamp: utcNaive));
      expect(utcProvider.deviceStatus, equals(DeviceOnlineStatus.online));
      expect(utcProvider.lastSeenText, contains('20s ago'));

      // 3. Old timestamp -> OFFLINE, then observing an id change -> ONLINE!
      final oldTs = DateTime(2026, 10, 8, 7, 50, 46);
      final changeProvider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(),
        fetchLatestReadingFn: () async => _makeReading(id: 10, timestamp: oldTs),
        fetchAlertsFn: () async => [],
        now: () => now,
        timestampsNormalized: false,
      );
      changeProvider.updateFromReading(_makeReading(id: 10, timestamp: oldTs));
      expect(changeProvider.deviceStatus, equals(DeviceOnlineStatus.offline));
      expect(changeProvider.lastSeenText, contains('d ago'));

      // New reading id observed while app is running -> ONLINE
      changeProvider.updateFromReading(_makeReading(id: 11, timestamp: oldTs));
      expect(changeProvider.deviceStatus, equals(DeviceOnlineStatus.online));

      // 95 seconds later with no further changes -> back to OFFLINE
      now = now.add(const Duration(seconds: 95));
      expect(changeProvider.deviceStatus, equals(DeviceOnlineStatus.offline));

      provider.dispose();
      utcProvider.dispose();
      changeProvider.dispose();
    });

    test('normalised timestamps: exactly one age is used (no 5 h shift)', () {
      final now = DateTime.now();
      ControlProvider make(DateTime ts) {
        final p = ControlProvider(
          sendCommandFn: (_) async => const PumpCommandSendResult(),
          fetchLatestReadingFn: () async => _makeReading(id: 1, timestamp: ts),
          fetchAlertsFn: () async => [],
          now: () => now,
          timestampsNormalized: true,
        );
        p.updateFromReading(_makeReading(id: 1, timestamp: ts));
        return p;
      }

      // Fresh reading (20 s old) -> ONLINE
      final fresh = make(now.subtract(const Duration(seconds: 20)));
      expect(fresh.deviceStatus, DeviceOnlineStatus.online);
      expect(fresh.lastSeenText, contains('20s ago'));

      // Exactly one UTC offset old (Pakistan: 5 h) must be OFFLINE, not
      // "fresh under the other interpretation" as the legacy heuristic allowed.
      final offset = now.timeZoneOffset.abs();
      final shifted = make(now.subtract(offset == Duration.zero
          ? const Duration(hours: 5)
          : offset));
      expect(shifted.deviceStatus, DeviceOnlineStatus.offline);
      expect(shifted.isOnBlocked, isTrue);

      // 9 h old reads as 9 h (it previously showed 4 h on a UTC+5 phone)
      final nineHours = make(now.subtract(const Duration(hours: 9, minutes: 5)));
      expect(nineHours.lastSeenText, 'Last data: 9h ago');

      fresh.dispose();
      shifted.dispose();
      nineHours.dispose();
    });

    test('handles rejected outcome from replaceable CommandConfirmer and reset works', () async {
      final now = DateTime(2026, 12, 14, 12, 0, 0);
      final confirmer = _FakeConfirmer(({
        required String command,
        required int? idAtSend,
        required int? activeCommandId,
      }) async {
        return const ConfirmationResult.rejected(
          reason: 'ESP32 safety guard refused ON (tank >= 95%)',
        );
      });

      final provider = ControlProvider(
        sendCommandFn: (_) async => const PumpCommandSendResult(commandId: 88),
        fetchAlertsFn: () async => [],
        confirmer: confirmer,
        now: () => now,
        pollInterval: const Duration(milliseconds: 15),
        commandTimeout: const Duration(seconds: 2),
        cooldownDuration: const Duration(seconds: 2),
      );

      provider.setCanControl(true);
      provider.updateFromReading(_makeReading(id: 50, timestamp: now));

      await provider.sendPumpCommand('ON');
      await Future.delayed(const Duration(milliseconds: 40));

      expect(provider.commandState, equals(CommandState.rejected));
      expect(provider.rejectionReason, contains('safety guard'));

      // Reset clears state and cooldown
      provider.resetCommandState();
      expect(provider.commandState, equals(CommandState.idle));
      expect(provider.rejectionReason, isNull);
      expect(provider.errorMessage, isNull);
      expect(provider.isInCooldown, isFalse);
      provider.dispose();
    });
  });
}
