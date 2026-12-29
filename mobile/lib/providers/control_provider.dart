import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/backend_alert.dart';
import '../models/pump_command.dart';
import '../models/sensor_reading.dart';
import '../services/api_service.dart';
import '../config/api_config.dart';
import '../config/app_constants.dart';

/// Tracks the current state of the real pump command lifecycle.
enum CommandState {
  idle,          // No command in progress
  sending,       // POST /api/command in flight
  waiting,       // Command queued while device online; awaiting the ESP32
  queuedOffline, // OFF command queued while device offline; still watching
  observed,      // Live readings show the pump changed, but no relay ACK (yet)
  confirmed,     // The ESP32 acknowledged this exact command
  rejected,      // Rejected/expired by backend or device safety guard
  timedOut,      // 60 seconds passed with no confirmation
  failed,        // POST request failed (network / non-2xx)
  blocked,       // Blocked locally by safety pre-check or sign-in check
}

/// Live connectivity status of the ESP32 node derived from telemetry.
enum DeviceOnlineStatus {
  checking, // First reading not yet observed
  online,   // Reading ID changed recently or timestamp is within threshold
  offline,  // No recent telemetry within threshold
}

/// Outcome of a single confirmation poll check.
enum ConfirmationOutcome {
  pending,
  confirmed,
  rejected,
}

/// Result returned by a [CommandConfirmer] poll check.
class ConfirmationResult {
  final ConfirmationOutcome outcome;
  final String? reason;
  final SensorReading? latestReading;
  final PumpCommand? latestCommand;

  const ConfirmationResult.pending({this.latestReading, this.latestCommand})
      : outcome = ConfirmationOutcome.pending,
        reason = null;

  /// Only for a real relay acknowledgement, never for a telemetry match.
  const ConfirmationResult.confirmed({this.latestReading, this.latestCommand})
      : outcome = ConfirmationOutcome.confirmed,
        reason = null;

  const ConfirmationResult.rejected({
    this.reason,
    this.latestReading,
    this.latestCommand,
  }) : outcome = ConfirmationOutcome.rejected;
}

/// Replaceable strategy for determining whether the ESP32 executed a queued command.
abstract class CommandConfirmer {
  Future<ConfirmationResult> check({
    required String command,
    required int? idAtSend,
    required int? activeCommandId,
  });
}

/// Fetches GET /api/readings/latest and always reports "pending": a reading
/// shows the pump's state but not WHY it changed (the ESP32 also switches the
/// pump by itself), so it can never confirm a command. [ControlProvider] uses
/// the reading for the separate, weaker [CommandState.observed].
class ReadingPoller implements CommandConfirmer {
  final Future<SensorReading> Function() fetchLatestReading;

  const ReadingPoller({required this.fetchLatestReading});

  @override
  Future<ConfirmationResult> check({
    required String command,
    required int? idAtSend,
    required int? activeCommandId,
  }) async {
    return ConfirmationResult.pending(latestReading: await fetchLatestReading());
  }
}

typedef SendPumpCommandFn = Future<PumpCommandSendResult> Function(String command);
typedef FetchLatestReadingFn = Future<SensorReading> Function();
typedef FetchAlertsFn = Future<List<BackendAlert>> Function();
typedef FetchRecentCommandsFn = Future<List<PumpCommand>> Function();
typedef ClockFn = DateTime Function();

/// Looks for the relay acknowledgement of the queued command.
///
/// Fetches the latest reading (through [telemetry]) and, if the POST returned a
/// command id, the matching row in GET /commands:
/// - acknowledged by the ESP32 with the requested pump state -> confirmed
/// - acknowledged with a different pump state -> rejected
/// - status `rejected` / `failed` -> rejected, with the backend's reason
/// - anything else, including a bare `executed` -> still pending; the
///   provider's timeout decides. `expired` is deliberately NOT terminal because
///   the backend also expires commands that were simply never picked up.
///
/// A failing GET /commands never blocks or fails the command.
class CommandStatusAwareConfirmer implements CommandConfirmer {
  final CommandConfirmer telemetry;
  final FetchRecentCommandsFn fetchRecentCommands;

  const CommandStatusAwareConfirmer({
    required this.telemetry,
    required this.fetchRecentCommands,
  });

  @override
  Future<ConfirmationResult> check({
    required String command,
    required int? idAtSend,
    required int? activeCommandId,
  }) async {
    // Both lookups run IN PARALLEL. Each backend call takes ~3 s on the
    // current server, so running them one after the other made every check
    // ~6 s long and delayed confirmations.
    Object? telemetryError;
    StackTrace? telemetryStack;
    final telemetryFuture = () async {
      try {
        return await telemetry.check(
          command: command,
          idAtSend: idAtSend,
          activeCommandId: activeCommandId,
        );
      } catch (e, st) {
        telemetryError = e;
        telemetryStack = st;
        return null;
      }
    }();
    final ackFuture = _checkCommandStatus(
      command: command,
      activeCommandId: activeCommandId,
    );

    final telemetryResult = await telemetryFuture;
    final ack = await ackFuture;
    if (ack != null) {
      final reading = telemetryResult?.latestReading;
      return ack.outcome == ConfirmationOutcome.confirmed
          ? ConfirmationResult.confirmed(
              latestReading: reading,
              latestCommand: ack.latestCommand,
            )
          : ConfirmationResult.rejected(
              reason: ack.reason,
              latestReading: reading,
              latestCommand: ack.latestCommand,
            );
    }

    final error = telemetryError;
    if (error != null) {
      // Preserve the original behaviour: a failed telemetry poll is reported
      // to the provider, which logs it and retries on the next tick.
      Error.throwWithStackTrace(error, telemetryStack ?? StackTrace.current);
    }
    return telemetryResult!;
  }

  Future<ConfirmationResult?> _checkCommandStatus({
    required String command,
    required int? activeCommandId,
  }) async {
    if (activeCommandId == null || activeCommandId <= 0) return null;

    final List<PumpCommand> commands;
    try {
      commands = await fetchRecentCommands();
    } catch (e) {
      debugPrint('CommandStatusAwareConfirmer: GET /commands failed (ignored): $e');
      return null;
    }

    PumpCommand? match;
    for (final c in commands) {
      if (c.commandId == activeCommandId) {
        match = c;
        break;
      }
    }
    if (match == null) return null;
    // Defensive: never let a different command's status settle this one.
    if (match.command.trim().toUpperCase() != command.trim().toUpperCase()) {
      return null;
    }

    if (match.relayConfirmed) {
      return ConfirmationResult.confirmed(latestCommand: match);
    }
    if (match.relayMismatch) {
      return ConfirmationResult.rejected(
        reason: 'The ESP32 replied, but the pump is not '
            '${command.trim().toUpperCase()}.',
        latestCommand: match,
      );
    }
    if (match.status == PumpCommandStatus.rejected) {
      return ConfirmationResult.rejected(
        reason: match.rejectionReason ??
            'Command was rejected by the device safety guard.',
        latestCommand: match,
      );
    }
    return null;
  }
}

class ControlProvider extends ChangeNotifier {
  static final String timeoutMessage =
      'No relay acknowledgement and no pump state change observed. The device may be offline, or its safety guard (tank >= ${AquaFlowConstants.pumpAutoOffLevel.toStringAsFixed(0)}% / trip) refused the command.';
  static String _alreadyInStateMessage(String command) =>
      'No relay acknowledgement received. The pump already read $command before '
      'this command, so the app cannot tell whether the ESP32 acted on it.';
  static const String signInRequiredMessage = 'Sign in to control the pump.';
  static const String queuedOfflineMessage =
      'Device offline - command queued. It will only take effect if the device comes back online.';

  final SendPumpCommandFn _sendCommandFn;
  final FetchAlertsFn _fetchAlertsFn;
  final CommandConfirmer _confirmer;
  final ClockFn _now;
  final Duration _pollInterval;
  final Duration _commandTimeout;
  final Duration _cooldownDuration;
  final int _onlineThresholdSec;

  /// True when reading timestamps are already correct absolute times
  /// (backend UTC converted by parseServerTime). Then exactly ONE age is
  /// computed. The legacy "try local and UTC" heuristic is only used when the
  /// backend's timezone is unknown: with normalised timestamps it would shift a
  /// reading by the UTC offset again and could make a 5-hour-old reading look
  /// fresh (falsely ONLINE, enabling Turn ON).
  final bool _timestampsNormalized;

  bool _currentPumpState = false;
  SensorReading? _latestReading;
  bool _hasObservedReading = false;
  int? _lastObservedReadingId;
  DateTime? _lastReadingChangeAt;

  bool _canControl = false;
  List<BackendAlert> _activeTripAlerts = const [];

  /// When trip alerts were last fetched successfully, and an in-flight fetch.
  /// Turn ON re-checks alerts only if they are older than [_alertsMaxAge], so a
  /// prefetch started when the confirm dialog opens removes ~3 s of waiting.
  DateTime? _alertsFetchedAt;
  Future<void>? _alertsInFlight;
  static const Duration _alertsMaxAge = Duration(seconds: 30);

  PumpCommand? _lastCommand;
  int? _activeCommandId;
  String? _pendingCommand;
  int? _idAtSend;
  DateTime? _commandSentAt;

  /// Whether the pump was last seen in the state OPPOSITE to the pending
  /// command. Without that, a matching reading proves nothing.
  bool _seenOppositeState = false;

  /// Identifies the current command, so that a slow poll started for an earlier
  /// command can never settle a later one.
  int _commandToken = 0;

  CommandState _commandState = CommandState.idle;
  String? _errorMessage;
  String? _blockReason;
  String? _rejectionReason;
  int _pollSeconds = 0;
  int _confirmedElapsedSeconds = 0;
  int _confirmedSequence = 0;

  // Re-entry guard covering the pre-send alert refresh, during which
  // [isBusy] is still false (prevents duplicate POSTs from double taps).
  bool _sendInFlight = false;

  Timer? _pollTimer;
  Timer? _timeoutTimer;
  Timer? _cooldownTimer;
  DateTime? _cooldownUntil;
  bool _isCheckingConfirmation = false;
  bool _disposed = false;

  /// When no [confirmer] is given, the default confirmer is:
  /// - production (`ControlProvider()`): latest reading + relay acknowledgement
  ///   ([CommandStatusAwareConfirmer] over GET /readings/latest and GET /commands);
  /// - [fetchRecentCommandsFn] given: the same, using the injected sources;
  /// - only [fetchLatestReadingFn] given (tests): readings only, so no real
  ///   network call is made and nothing can be relay-confirmed.
  ControlProvider({
    SendPumpCommandFn? sendCommandFn,
    FetchLatestReadingFn? fetchLatestReadingFn,
    FetchAlertsFn? fetchAlertsFn,
    FetchRecentCommandsFn? fetchRecentCommandsFn,
    CommandConfirmer? confirmer,
    ClockFn? now,
    Duration? pollInterval,
    Duration? commandTimeout,
    Duration? cooldownDuration,
    int onlineThresholdSec = AquaFlowConstants.deviceOnlineThresholdSec,
    bool timestampsNormalized = ApiConfig.serverTimestampsAreUtc,
  })  : _sendCommandFn = sendCommandFn ?? ApiService.sendPumpCommand,
        _fetchAlertsFn = fetchAlertsFn ?? ApiService.getAlerts,
        _confirmer = confirmer ??
            _buildDefaultConfirmer(
              fetchLatestReadingFn: fetchLatestReadingFn,
              fetchRecentCommandsFn: fetchRecentCommandsFn,
            ),
        _now = now ?? DateTime.now,
        _pollInterval = pollInterval ??
            const Duration(seconds: AquaFlowConstants.commandPollSec),
        _commandTimeout = commandTimeout ??
            const Duration(seconds: AquaFlowConstants.commandTimeoutSec),
        _cooldownDuration = cooldownDuration ??
            const Duration(seconds: AquaFlowConstants.commandCooldownSec),
        _onlineThresholdSec = onlineThresholdSec,
        _timestampsNormalized = timestampsNormalized;

  static CommandConfirmer _buildDefaultConfirmer({
    FetchLatestReadingFn? fetchLatestReadingFn,
    FetchRecentCommandsFn? fetchRecentCommandsFn,
  }) {
    final telemetry = ReadingPoller(
      fetchLatestReading: fetchLatestReadingFn ?? ApiService.getCurrentReading,
    );
    final commandsFn = fetchRecentCommandsFn ??
        (fetchLatestReadingFn == null ? ApiService.getRecentCommands : null);
    if (commandsFn == null) return telemetry;
    return CommandStatusAwareConfirmer(
      telemetry: telemetry,
      fetchRecentCommands: commandsFn,
    );
  }

  // ── Public Getters ────────────────────────────────────────────────────────
  bool get currentPumpState => _currentPumpState;
  SensorReading? get latestReading => _latestReading;
  PumpCommand? get lastCommand => _lastCommand;
  int? get activeCommandId => _activeCommandId;
  String? get pendingCommand => _pendingCommand;
  CommandState get commandState => _commandState;
  String? get errorMessage => _errorMessage;
  String? get blockReason => _blockReason;
  String? get rejectionReason => _rejectionReason;
  int get pollSeconds => _pollSeconds;
  int get confirmedElapsedSeconds => _confirmedElapsedSeconds;

  /// Increments whenever a command reaches [CommandState.observed] or
  /// [CommandState.confirmed], so screens know to refresh the live reading.
  int get confirmedSequence => _confirmedSequence;
  bool get canControl => _canControl;
  List<BackendAlert> get activeTripAlerts => List.unmodifiable(_activeTripAlerts);

  bool get isBusy =>
      _commandState == CommandState.sending ||
      _commandState == CommandState.waiting ||
      _commandState == CommandState.queuedOffline;

  bool get isInCooldown =>
      _cooldownUntil != null && _now().isBefore(_cooldownUntil!);

  bool get isTankFull =>
      (_latestReading?.waterLevelPercent ?? 0.0) >=
      AquaFlowConstants.pumpAutoOffLevel;

  bool get hasActiveTripAlert => _activeTripAlerts.isNotEmpty;

  /// Online if (a) reading id changed while running within threshold, OR
  /// (b) latest reading timestamp is within threshold under UTC OR local interpretation.
  DeviceOnlineStatus get deviceStatus {
    if (!_hasObservedReading || _latestReading == null) {
      return DeviceOnlineStatus.checking;
    }

    final currentTime = _now();

    // (a) Observed reading id change while running
    if (_lastReadingChangeAt != null) {
      final sinceChange = currentTime.difference(_lastReadingChangeAt!).inSeconds;
      if (sinceChange >= 0 && sinceChange <= _onlineThresholdSec) {
        return DeviceOnlineStatus.online;
      }
    }

    // (b) Timestamp freshness
    final ts = _latestReading!.timestamp;
    const maxFutureSkewSec = 5;
    if (_timestampsNormalized) {
      final ageSec = currentTime.difference(ts).inSeconds;
      return ageSec >= -maxFutureSkewSec && ageSec <= _onlineThresholdSec
          ? DeviceOnlineStatus.online
          : DeviceOnlineStatus.offline;
    }

    // Legacy: timezone unknown -> accept either local or UTC interpretation.
    final localDt = ts.isUtc ? ts.toLocal() : ts;
    final localNow = currentTime.isUtc ? currentTime.toLocal() : currentTime;
    final localAgeSec = localNow.difference(localDt).inSeconds;

    final utcDt = ts.isUtc
        ? ts
        : DateTime.utc(
            ts.year,
            ts.month,
            ts.day,
            ts.hour,
            ts.minute,
            ts.second,
            ts.millisecond,
            ts.microsecond,
          );
    final utcNow = currentTime.toUtc();
    final utcAgeSec = utcNow.difference(utcDt).inSeconds;

    final localFresh =
        localAgeSec >= -maxFutureSkewSec && localAgeSec <= _onlineThresholdSec;
    final utcFresh =
        utcAgeSec >= -maxFutureSkewSec && utcAgeSec <= _onlineThresholdSec;

    if (localFresh || utcFresh) {
      return DeviceOnlineStatus.online;
    }

    return DeviceOnlineStatus.offline;
  }

  bool get isDeviceOnline => deviceStatus == DeviceOnlineStatus.online;

  /// Human-readable age derived from the latest reading timestamp.
  /// Avoids picking an interpretation that places a naive timestamp in the future.
  String get lastSeenText {
    final reading = _latestReading;
    if (!_hasObservedReading || reading == null) {
      return 'Checking...';
    }

    final currentTime = _now();
    final ts = reading.timestamp;

    if (_timestampsNormalized) {
      final age = currentTime.difference(ts);
      return _formatLastSeen(age.isNegative ? Duration.zero : age);
    }

    final localDt = ts.isUtc ? ts.toLocal() : ts;
    final localNow = currentTime.isUtc ? currentTime.toLocal() : currentTime;
    final localDiff = localNow.difference(localDt);

    final utcDt = ts.isUtc
        ? ts
        : DateTime.utc(
            ts.year,
            ts.month,
            ts.day,
            ts.hour,
            ts.minute,
            ts.second,
            ts.millisecond,
            ts.microsecond,
          );
    final utcNow = currentTime.toUtc();
    final utcDiff = utcNow.difference(utcDt);

    const maxFutureSkew = Duration(seconds: 5);
    final localIsFuture = localDiff < -maxFutureSkew;
    final utcIsFuture = utcDiff < -maxFutureSkew;

    Duration chosen;
    if (localIsFuture && !utcIsFuture) {
      chosen = utcDiff;
    } else if (utcIsFuture && !localIsFuture) {
      chosen = localDiff;
    } else if (!localIsFuture && !utcIsFuture) {
      chosen = localDiff <= utcDiff ? localDiff : utcDiff;
    } else {
      // Both appear slightly in the future (clock skew)
      chosen = localDiff.abs() <= utcDiff.abs() ? localDiff : utcDiff;
    }

    return _formatLastSeen(chosen);
  }

  static String _formatLastSeen(Duration chosen) {
    if (chosen.inSeconds <= 5) {
      return 'Last data: just now';
    }
    if (chosen.inSeconds < 60) {
      return 'Last data: ${chosen.inSeconds}s ago';
    }
    if (chosen.inMinutes < 60) {
      return 'Last data: ${chosen.inMinutes}m ago';
    }
    if (chosen.inHours < 24) {
      return 'Last data: ${chosen.inHours}h ago';
    }
    return 'Last data: ${chosen.inDays}d ago';
  }

  /// Safety & role pre-check for a given command ('ON' or 'OFF').
  /// Returns null if allowed, or a human-readable reason if blocked.
  /// Any signed-in user (resident or admin) may control the pump; the safety
  /// guards below apply to everyone.
  String? blockReasonFor(String command, {bool? canControl}) {
    final allowed = canControl ?? _canControl;
    if (!allowed) {
      return signInRequiredMessage;
    }

    final normalized = command.trim().toUpperCase();
    // OFF is NEVER blocked for signed-in users (even when offline, tank full, or trip active).
    if (normalized == 'OFF') {
      return null;
    }

    if (normalized == 'ON') {
      if (!isDeviceOnline) {
        if (deviceStatus == DeviceOnlineStatus.checking) {
          return 'Checking device status - Turn ON disabled until ESP32 is online.';
        }
        return 'Device is offline ($lastSeenText) - Turn ON blocked.';
      }

      if (isTankFull) {
        final pct = _latestReading!.waterLevelPercent.toStringAsFixed(0);
        final limit = AquaFlowConstants.pumpAutoOffLevel.toStringAsFixed(0);
        return 'Tank level is $pct% (>= $limit%) - Turn ON blocked by safety guard.';
      }

      if (hasActiveTripAlert) {
        final type = _activeTripAlerts.first.alertType.toUpperCase();
        final label = type.contains('DRY_RUN') ? 'Dry-run trip' : 'Overflow trip';
        return '$label active - Turn ON blocked until alert is resolved.';
      }
    }

    return null;
  }

  String? get onBlockReason => blockReasonFor('ON');
  String? get offBlockReason => blockReasonFor('OFF');
  bool get isOnBlocked => onBlockReason != null;
  bool get isOffBlocked => offBlockReason != null;

  // ── State Updaters ────────────────────────────────────────────────────────

  /// Sync "may control the pump" from AuthProvider: true for any signed-in
  /// user. Defaults to false (fail-closed) when no user is signed in.
  void setCanControl(bool canControl) {
    if (_canControl == canControl) return;
    _canControl = canControl;
    _notifySafe();
  }

  /// Kept for backward compatibility with existing callers/tests.
  void setCurrentPumpState(bool pumpState) {
    if (_currentPumpState == pumpState) return;
    _currentPumpState = pumpState;
    _notifySafe();
  }

  /// Additive telemetry updater: tracks reading id changes for online detection,
  /// latest water level for the tank-full safety guard, and live pump state when idle.
  /// While a command is waiting, a reading pushed here by the Home screen's
  /// own 5 s refresh can mark it observed immediately, without the poll.
  void updateFromReading(SensorReading reading) {
    final changed = _ingestReadingSilently(reading);
    if (_readingShowsChange(reading)) {
      _markObserved(_pendingCommand!);
      return;
    }
    if (changed) {
      _notifySafe();
    }
  }

  /// True when [reading] shows the pump CHANGING to the requested state after
  /// the command was sent. A pump that was already in that state, or a reading
  /// taken before the command, does not count.
  bool _readingShowsChange(SensorReading reading) {
    final command = _pendingCommand;
    if (command == null) return false;
    if (_commandState != CommandState.waiting &&
        _commandState != CommandState.queuedOffline) {
      return false;
    }
    if (_idAtSend != null && reading.id <= _idAtSend!) return false;

    final isOpposite = reading.pumpState != (command == 'ON');
    if (isOpposite || !_takenAfterSend(reading)) {
      _seenOppositeState = isOpposite;
      return false;
    }
    return _seenOppositeState;
  }

  bool _takenAfterSend(SensorReading reading) {
    final sentAt = _commandSentAt;
    if (sentAt == null || !_timestampsNormalized) return true;
    // Server timestamps have whole-second precision; allow for that.
    return !reading.timestamp
        .isBefore(sentAt.subtract(const Duration(seconds: 2)));
  }

  bool _ingestReadingSilently(SensorReading reading) {
    final prevStatus = deviceStatus;
    final prevPump = _currentPumpState;
    final prevId = _latestReading?.id;
    final prevLevel = _latestReading?.waterLevelPercent;
    final prevTs = _latestReading?.timestamp;

    if (_lastObservedReadingId != null && reading.id != _lastObservedReadingId) {
      _lastReadingChangeAt = _now();
    }
    _lastObservedReadingId = reading.id;
    _latestReading = reading;
    _hasObservedReading = true;

    if (!isBusy) {
      _currentPumpState = reading.pumpState;
    }

    return prevId != reading.id ||
        prevPump != _currentPumpState ||
        prevLevel != reading.waterLevelPercent ||
        prevTs != reading.timestamp ||
        prevStatus != deviceStatus;
  }

  /// Refreshes unresolved DRY_RUN / OVERFLOW alerts from GET /api/alerts.
  /// If the alert fetch fails, does NOT block pump commands.
  Future<void> refreshAlerts() {
    return _alertsInFlight ??= _refreshAlertsOnce().whenComplete(() {
      _alertsInFlight = null;
    });
  }

  /// Starts an alert refresh in the background (e.g. when the Turn ON
  /// confirmation dialog opens) so the safety data is fresh when sending.
  void prefetchSafetyChecks() {
    unawaited(refreshAlerts());
  }

  Future<void> _refreshAlertsOnce() async {
    try {
      final alerts = await _fetchAlertsFn();
      _alertsFetchedAt = _now();
      final trips = alerts.where((a) {
        if (a.resolved != 0 || a.isJunkSensorData) return false;
        final type = a.alertType.toUpperCase();
        return type.contains('DRY_RUN') || type.contains('OVERFLOW');
      }).toList();

      final prevIds = _activeTripAlerts.map((a) => a.id).toSet();
      final nextIds = trips.map((a) => a.id).toSet();
      final changed = prevIds.length != nextIds.length ||
          !prevIds.containsAll(nextIds);

      _activeTripAlerts = trips;
      if (changed) {
        _notifySafe();
      }
    } catch (e) {
      debugPrint('ControlProvider: refreshAlerts failed (non-blocking): $e');
    }
  }

  // ── Command Execution ─────────────────────────────────────────────────────

  Future<void> sendPumpCommand(String command, {bool? canControl}) async {
    final normalized = command.trim().toUpperCase();
    if (normalized != 'ON' && normalized != 'OFF') {
      return;
    }

    // 1. Double-tap guard while in flight or awaiting confirmation
    if (isBusy) return;

    // 2. Post-terminal cooldown guard
    if (isInCooldown) return;

    // 2b. Re-entry guard: the ON alert refresh below is awaited while the
    // state is still idle, so a second tap could otherwise queue a duplicate.
    if (_sendInFlight) return;
    _sendInFlight = true;
    try {
      await _dispatchPumpCommand(normalized, canControl: canControl);
    } finally {
      _sendInFlight = false;
    }
  }

  Future<void> _dispatchPumpCommand(String normalized, {bool? canControl}) async {
    // 3. Make sure trip alerts are fresh before sending ON (non-blocking on
    // fetch error). Skipped only when they were fetched in the last 30 s (e.g.
    // by the prefetch started when the confirm dialog opened) AND show no
    // active trip; a cached trip is always re-checked so a cleared alarm never
    // blocks on stale data. Joins a prefetch that is still running.
    if (normalized == 'ON') {
      final fetchedAt = _alertsFetchedAt;
      final fresh = fetchedAt != null &&
          _now().difference(fetchedAt) < _alertsMaxAge &&
          _alertsInFlight == null &&
          !hasActiveTripAlert;
      if (!fresh) {
        await refreshAlerts();
        if (_disposed) return;
      }
    }

    // 4. Safety & role pre-checks
    final reason = blockReasonFor(normalized, canControl: canControl);
    if (reason != null) {
      _commandState = CommandState.blocked;
      _blockReason = reason;
      _errorMessage = reason;
      _rejectionReason = null;
      _startCooldown();
      _notifySafe();
      return;
    }

    // 5. Prepare & POST command
    _stopPolling(); // an observed command may still be waiting for its ACK
    _commandToken++;
    _idAtSend = _latestReading?.id;
    _seenOppositeState = _latestReading != null &&
        _latestReading!.pumpState != (normalized == 'ON');
    _pendingCommand = normalized;
    _activeCommandId = null;
    _errorMessage = null;
    _blockReason = null;
    _rejectionReason = null;
    _pollSeconds = 0;
    _commandSentAt = _now();
    _commandState = CommandState.sending;
    _notifySafe();

    try {
      final result = await _sendCommandFn(normalized);
      if (_disposed) return;

      _activeCommandId = result.commandId;

      // Handle terminal backend statuses if ever returned directly
      if (result.status == PumpCommandStatus.rejected ||
          result.status == PumpCommandStatus.expired) {
        _commandState = CommandState.rejected;
        _rejectionReason = result.rejectionReason ??
            result.message ??
            'Command was ${result.status.name} by the server.';
        _startCooldown();
        _notifySafe();
        return;
      }

      // Record queued command (NEVER treat "accepted" as confirmed)
      final queuedAt = _now();
      _lastCommand = PumpCommand(
        commandId: result.commandId ?? 0,
        command: normalized,
        queuedAt: queuedAt,
        relayConfirmed: false,
        rawStatus: result.rawStatus ?? 'pending',
        status: result.status == PumpCommandStatus.unknown
            ? PumpCommandStatus.pending
            : result.status,
      );

      final offlineNow = !isDeviceOnline;
      _commandState =
          offlineNow ? CommandState.queuedOffline : CommandState.waiting;
      _notifySafe();

      _startPolling(normalized);
    } catch (e) {
      if (_disposed) return;
      _stopPolling();
      _commandState = CommandState.failed;
      _errorMessage = e.toString().replaceFirst('Exception: ', '');
      _startCooldown();
      _notifySafe();
    }
  }

  void _startPolling(String command) {
    _stopPolling();

    _timeoutTimer = Timer(_commandTimeout, _onTimeout);
    _pollTimer = Timer.periodic(_pollInterval, (_) {
      _checkConfirmation(command);
    });
  }

  Future<void> _checkConfirmation(String command) async {
    if (_disposed || _isCheckingConfirmation || !_awaitingAck) return;
    _isCheckingConfirmation = true;
    final token = _commandToken;

    final elapsedByClock = _commandSentAt != null
        ? _now().difference(_commandSentAt!).inSeconds
        : 0;
    _pollSeconds = math.max(
      _pollSeconds + _pollInterval.inSeconds,
      elapsedByClock,
    );

    try {
      final result = await _confirmer.check(
        command: command,
        idAtSend: _idAtSend,
        activeCommandId: _activeCommandId,
      );
      if (_disposed || token != _commandToken || !_awaitingAck) return;

      final reading = result.latestReading;
      if (reading != null) _ingestReadingSilently(reading);

      switch (result.outcome) {
        case ConfirmationOutcome.confirmed:
          _markConfirmed(command, latestCommand: result.latestCommand);
          return;

        case ConfirmationOutcome.rejected:
          _stopPolling();
          _rejectionReason = result.reason ??
              'Command was rejected by the device safety guard.';
          _lastCommand = PumpCommand(
            commandId:
                _activeCommandId ?? result.latestCommand?.commandId ?? 0,
            command: command,
            queuedAt: _commandSentAt ?? _now(),
            relayConfirmed: false,
            rawStatus: 'rejected',
            status: PumpCommandStatus.rejected,
            rejectionReason: _rejectionReason,
          );
          _commandState = CommandState.rejected;
          _startCooldown();
          _notifySafe();
          return;

        case ConfirmationOutcome.pending:
          if (reading != null && _readingShowsChange(reading)) {
            _markObserved(command);
            return;
          }
          _notifySafe();
          return;
      }
    } catch (e) {
      debugPrint('ControlProvider: confirmation poll error (retrying): $e');
      if (!_disposed && token == _commandToken && isBusy) {
        _notifySafe();
      }
    } finally {
      _isCheckingConfirmation = false;
    }
  }

  /// A command is still open for an acknowledgement while busy, and also after
  /// it was only observed (until the command timeout).
  bool get _awaitingAck => isBusy || _commandState == CommandState.observed;

  /// Live readings show the change, but the relay has not acknowledged it.
  /// Polling continues until the timeout, so a late ACK upgrades this to
  /// [CommandState.confirmed].
  void _markObserved(String command) {
    _settle(command, CommandState.observed);
  }

  /// The ESP32 acknowledged this command.
  void _markConfirmed(String command, {PumpCommand? latestCommand}) {
    _stopPolling();
    _settle(command, CommandState.confirmed, latestCommand: latestCommand);
  }

  void _settle(String command, CommandState state, {PumpCommand? latestCommand}) {
    if (_disposed) return;
    final acked = state == CommandState.confirmed;
    final wasBusy = isBusy;
    final elapsedByClock = _commandSentAt != null
        ? _now().difference(_commandSentAt!).inSeconds
        : _pollSeconds;
    _pollSeconds = math.max(_pollSeconds, elapsedByClock);
    _confirmedElapsedSeconds = _pollSeconds;
    // After "observed" the live readings already own the pump state.
    if (wasBusy) _currentPumpState = command == 'ON';
    _confirmedSequence++;
    _lastCommand = PumpCommand(
      commandId: _activeCommandId ?? latestCommand?.commandId ?? 0,
      command: command,
      queuedAt: _commandSentAt ?? _now(),
      relayConfirmed: acked,
      confirmationTime: acked ? latestCommand?.confirmationTime ?? _now() : null,
      responseTimeSeconds: _pollSeconds,
      rawStatus: latestCommand?.rawStatus,
      status: acked ? PumpCommandStatus.executed : PumpCommandStatus.observed,
      source: latestCommand?.source,
    );
    _commandState = state;
    if (wasBusy) _startCooldown();
    _notifySafe();
  }

  void _onTimeout() {
    if (_disposed) return;
    _stopPolling();
    if (!isBusy) return; // already observed: it just never got an ACK
    _commandState = CommandState.timedOut;
    final command = _pendingCommand;
    final alreadyInState = command != null &&
        _latestReading != null &&
        !_seenOppositeState &&
        _latestReading!.pumpState == (command == 'ON');
    _errorMessage =
        alreadyInState ? _alreadyInStateMessage(command) : timeoutMessage;
    // Mark the queued command as unconfirmed so the "Last Command" card
    // stops reporting it as "Pending" after the confirmation window closed.
    final last = _lastCommand;
    if (last != null && !last.relayConfirmed) {
      _lastCommand = PumpCommand(
        commandId: last.commandId,
        command: last.command,
        queuedAt: last.queuedAt,
        relayConfirmed: false,
        rawStatus: 'timed_out',
        status: PumpCommandStatus.expired,
        source: last.source,
        emergency: last.emergency,
      );
    }
    _startCooldown();
    _notifySafe();
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    if (_cooldownDuration <= Duration.zero) {
      _cooldownUntil = null;
      return;
    }
    _cooldownUntil = _now().add(_cooldownDuration);
    _cooldownTimer = Timer(_cooldownDuration, () {
      _cooldownUntil = null;
      _notifySafe();
    });
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _timeoutTimer?.cancel();
    _pollTimer = null;
    _timeoutTimer = null;
  }

  /// Resets state to idle (wired to Dismiss and Retry actions).
  void resetCommandState() {
    _stopPolling();
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
    _cooldownUntil = null;
    _commandState = CommandState.idle;
    _errorMessage = null;
    _blockReason = null;
    _rejectionReason = null;
    _pendingCommand = null;
    _commandToken++;
    _pollSeconds = 0;
    _notifySafe();
  }

  /// Clears everything tied to the signed-in user on logout, so the next
  /// person does not see the previous user's last command, an in-progress
  /// confirmation poll, or their control permission. Live telemetry (device
  /// status, latest reading) is not user-specific and is kept.
  void resetForLogout() {
    _canControl = false;
    _lastCommand = null;
    _activeCommandId = null;
    _idAtSend = null;
    _commandSentAt = null;
    _confirmedElapsedSeconds = 0;
    _activeTripAlerts = const [];
    resetCommandState(); // stops polling/cooldown and notifies
  }

  void _notifySafe() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopPolling();
    _cooldownTimer?.cancel();
    super.dispose();
  }
}
