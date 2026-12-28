enum PumpCommandType { on, off }

enum PumpMode { auto, manualOn, manualOff }

class PumpCommand {
  final PumpCommandType command;
  final PumpMode mode;
  final DateTime timestamp;
  final bool confirmed;
  final int? responseTimeMs;

  PumpCommand({
    required this.command,
    required this.mode,
    required this.timestamp,
    this.confirmed = false,
    this.responseTimeMs,
  });

  factory PumpCommand.fromJson(Map<String, dynamic> json) {
    return PumpCommand(
      command: json['command'] == 'ON' ? PumpCommandType.on : PumpCommandType.off,
      mode: _parseMode(json['mode']),
      timestamp: DateTime.tryParse(json['timestamp'] ?? '') ?? DateTime.now(),
      confirmed: json['confirmed'] ?? false,
      responseTimeMs: json['response_time_ms'],
    );
  }

  static PumpMode _parseMode(String? mode) {
    switch (mode) {
      case 'manual_on':
        return PumpMode.manualOn;
      case 'manual_off':
        return PumpMode.manualOff;
      default:
        return PumpMode.auto;
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'command': command == PumpCommandType.on ? 'ON' : 'OFF',
      'mode': mode.name,
      'timestamp': timestamp.toIso8601String(),
      'confirmed': confirmed,
      'response_time_ms': responseTimeMs,
    };
  }

  String get displayText => command == PumpCommandType.on ? 'Pump ON' : 'Pump OFF';
  String get statusText => confirmed ? 'Confirmed by ESP32' : 'Pending';
}

class CommandResponse {
  final bool success;
  final String message;
  final DateTime timestamp;

  CommandResponse({
    required this.success,
    required this.message,
    required this.timestamp,
  });

  factory CommandResponse.fromJson(Map<String, dynamic> json) {
    return CommandResponse(
      success: json['success'] ?? false,
      message: json['message'] ?? '',
      timestamp: DateTime.tryParse(json['timestamp'] ?? '') ?? DateTime.now(),
    );
  }
}