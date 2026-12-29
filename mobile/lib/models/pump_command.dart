// lib/models/pump_command.dart

import 'dart:convert';
import '../utils/server_time.dart';

/// Normalized lifecycle status for a backend pump command.
/// Note: none of these proves that the relay switched. [accepted] only means the
/// server queued the command; the proof is [PumpCommand.relayConfirmed].
enum PumpCommandStatus {
  pending,
  accepted,
  executed,

  /// Set by the app only: live readings show the pump changed to the requested
  /// state, but the ESP32 has not acknowledged the command.
  observed,
  rejected,
  expired,
  unknown;

  static PumpCommandStatus fromRaw(
    String? raw, {
    bool? executedFlag,
  }) {
    if (executedFlag == true) {
      return PumpCommandStatus.executed;
    }
    final normalized = raw?.trim().toLowerCase() ?? '';
    switch (normalized) {
      case 'executed':
      case 'completed':
      case 'confirmed':
        return PumpCommandStatus.executed;
      case 'rejected':
      case 'refused':
      case 'failed':
        return PumpCommandStatus.rejected;
      case 'expired':
      case 'timed_out':
      case 'timeout':
        return PumpCommandStatus.expired;
      case 'accepted':
        return PumpCommandStatus.accepted;
      case 'pending':
      case 'queued':
        return PumpCommandStatus.pending;
      default:
        return PumpCommandStatus.unknown;
    }
  }
}

/// Typed result returned by POST /api/command.
/// Tolerates any response body shape (JSON map with/without id/status, plain text, or empty body).
class PumpCommandSendResult {
  final int? commandId;
  final String? rawStatus;
  final PumpCommandStatus status;
  final String? message;
  final String? rejectionReason;

  const PumpCommandSendResult({
    this.commandId,
    this.rawStatus,
    this.status = PumpCommandStatus.unknown,
    this.message,
    this.rejectionReason,
  });

  factory PumpCommandSendResult.fromResponseBody(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) {
      return const PumpCommandSendResult();
    }
    try {
      final decoded = json.decode(trimmed);
      if (decoded is Map<String, dynamic>) {
        final rawId = decoded['command_id'] ?? decoded['id'];
        final rawStatus = decoded['status']?.toString();
        final executedFlag = decoded['executed'] == true || decoded['executed'] == 1;
        return PumpCommandSendResult(
          commandId: rawId != null ? int.tryParse(rawId.toString()) : null,
          rawStatus: rawStatus,
          status: PumpCommandStatus.fromRaw(
            rawStatus,
            executedFlag: executedFlag,
          ),
          message: decoded['message']?.toString(),
          rejectionReason: (decoded['rejection_reason'] ?? decoded['reason'])?.toString(),
        );
      }
      return PumpCommandSendResult(message: trimmed);
    } catch (_) {
      return PumpCommandSendResult(message: trimmed);
    }
  }
}

class PumpCommand {
  final int commandId;
  final String command;
  final DateTime queuedAt;

  /// True only when the ESP32 acknowledged this command AND reported the
  /// requested pump state. The server's `status` alone never sets this.
  final bool relayConfirmed;

  /// The ESP32 acknowledged the command but reported a different pump state.
  final bool relayMismatch;
  final DateTime? confirmationTime;
  final int? responseTimeSeconds;

  // Extended backend fields
  final String? rawStatus;
  final PumpCommandStatus status;
  final String? source;
  final bool emergency;
  final int? responseTimeMs;
  final String? rejectionReason;

  PumpCommand({
    required this.commandId,
    required this.command,
    required this.queuedAt,
    required this.relayConfirmed,
    this.relayMismatch = false,
    this.confirmationTime,
    this.responseTimeSeconds,
    this.rawStatus,
    PumpCommandStatus? status,
    this.source,
    this.emergency = false,
    this.responseTimeMs,
    this.rejectionReason,
  }) : status = status ??
            (relayConfirmed
                ? PumpCommandStatus.executed
                : PumpCommandStatus.fromRaw(rawStatus));

  factory PumpCommand.empty() {
    return PumpCommand(
      commandId: 0,
      command: 'OFF',
      queuedAt: DateTime.now(),
      relayConfirmed: false,
      status: PumpCommandStatus.unknown,
    );
  }

  factory PumpCommand.fromJson(Map<String, dynamic> json) {
    final rawStatus = json['status']?.toString();
    final executedFlag = json['executed'] == true || json['executed'] == 1;
    final parsedStatus = PumpCommandStatus.fromRaw(
      rawStatus,
      executedFlag: executedFlag,
    );

    final rawResponseMs = json['response_time_ms'];
    final parsedResponseMs =
        rawResponseMs != null ? int.tryParse(rawResponseMs.toString()) : null;

    final rawResponseSec = json['response_time_seconds'];
    final parsedResponseSec = rawResponseSec != null
        ? int.tryParse(rawResponseSec.toString())
        : (parsedResponseMs != null && parsedResponseMs > 0
            ? (parsedResponseMs / 1000).round()
            : null);

    final rawEmergency = json['emergency'];
    final parsedEmergency = rawEmergency == true ||
        rawEmergency == 1 ||
        rawEmergency?.toString() == '1' ||
        rawEmergency?.toString().toLowerCase() == 'true';

    final command =
        (json['command'] ?? json['pump_command'] ?? 'OFF').toString();

    // Relay acknowledgement, as sent by GET /commands. `acked_at` stays null
    // and `ack_status` is "relay_not_confirmed" until the ESP32 has called
    // POST /commands/<id>/ack.
    final rawAckedAt = json['acked_at'];
    final acked = rawAckedAt != null &&
        json['ack_status']?.toString() != 'relay_not_confirmed';
    final reportedPump = _parsePumpState(json['executed_pump_status']);
    final requestedPump = command.trim().toUpperCase() == 'ON';
    final mismatch = json['ack_mismatch'] == true || json['ack_mismatch'] == 1;
    final reportedOther = reportedPump != null && reportedPump != requestedPump;

    return PumpCommand(
      commandId:
          int.tryParse((json['command_id'] ?? json['id'] ?? 0).toString()) ?? 0,
      command: command,
      queuedAt: parseServerTime(json['queued_at'] ?? json['timestamp']) ??
          DateTime.now(),
      relayConfirmed: acked && !mismatch && reportedPump == requestedPump,
      relayMismatch: acked && (mismatch || reportedOther),
      confirmationTime: acked ? parseServerTime(rawAckedAt) : null,
      responseTimeSeconds: parsedResponseSec,
      rawStatus: rawStatus,
      status: parsedStatus,
      source: json['source']?.toString(),
      emergency: parsedEmergency,
      responseTimeMs: parsedResponseMs,
      rejectionReason:
          (json['rejection_reason'] ?? json['reason'])?.toString(),
    );
  }

  /// Tolerates 1/0, true/false and "ON"/"OFF"; null when absent or unknown.
  static bool? _parsePumpState(Object? raw) {
    switch (raw?.toString().trim().toUpperCase()) {
      case '1':
      case 'TRUE':
      case 'ON':
        return true;
      case '0':
      case 'FALSE':
      case 'OFF':
        return false;
      default:
        return null;
    }
  }
}
