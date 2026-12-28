import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/pump_command.dart';
import '../models/sensor_reading.dart';
import '../services/api_service.dart';
import '../config/constants.dart';

class PumpControlProvider extends ChangeNotifier {
  final ApiService _apiService;
  Timer? _overrideTimer;

  PumpMode _mode = PumpMode.auto;
  bool _pumpOn = false;
  bool _loading = false;
  String? _error;
  DateTime? _lastCommandTime;
  List<PumpCommand> _commandLog = [];
  int _remainingSeconds = 0;

  PumpMode get mode => _mode;
  bool get pumpOn => _pumpOn;
  bool get loading => _loading;
  String? get error => _error;
  DateTime? get lastCommandTime => _lastCommandTime;
  List<PumpCommand> get commandLog => List.unmodifiable(_commandLog);
  int get remainingSeconds => _remainingSeconds;

  bool get isManualOverride => _mode != PumpMode.auto;
  int get remainingMinutes => (_remainingSeconds / 60).ceil();

  PumpControlProvider({required ApiService apiService}) : _apiService = apiService;

  void updateFromSensor(SensorReading reading) {
    _pumpOn = reading.pumpOn;
    _checkEmergencyOverrides(reading);
    notifyListeners();
  }

  void _checkEmergencyOverrides(SensorReading reading) {
    if (_mode != PumpMode.auto) {
      if (reading.waterLevel < AppConstants.waterLevelCritical) {
        _mode = PumpMode.auto;
        _pumpOn = false;
        _cancelOverrideTimer();
      } else if (reading.tds > AppConstants.tdsEmergencyLimit) {
        _mode = PumpMode.auto;
        _pumpOn = true;
        _cancelOverrideTimer();
      }
    }
  }

  Future<void> sendCommand(PumpCommandType commandType) async {
    _loading = true;
    _error = null;
    notifyListeners();

    final command = PumpCommand(
      command: commandType,
      mode: commandType == PumpCommandType.on ? PumpMode.manualOn : PumpMode.manualOff,
      timestamp: DateTime.now(),
    );

    try {
      final response = await _apiService.sendPumpCommand(command);
      if (response.success) {
        _pumpOn = commandType == PumpCommandType.on;
        _mode = commandType == PumpCommandType.on ? PumpMode.manualOn : PumpMode.manualOff;
        _lastCommandTime = DateTime.now();
        _startOverrideTimer();
        _addToLog(command.copyWith(confirmed: true));
      } else {
        _error = response.message;
        _addToLog(command);
      }
    } catch (e) {
      _error = e.toString();
      _addToLog(command);
    }

    _loading = false;
    notifyListeners();
  }

  void _startOverrideTimer() {
    _cancelOverrideTimer();
    _remainingSeconds = AppConstants.manualOverrideMinutes * 60;
    _overrideTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _remainingSeconds--;
      if (_remainingSeconds <= 0) {
        _mode = PumpMode.auto;
        _cancelOverrideTimer();
      }
      notifyListeners();
    });
  }

  void _cancelOverrideTimer() {
    _overrideTimer?.cancel();
    _overrideTimer = null;
  }

  void _addToLog(PumpCommand command) {
    _commandLog.insert(0, command);
    if (_commandLog.length > 5) {
      _commandLog = _commandLog.take(5).toList();
    }
  }

  void resumeAuto() {
    _mode = PumpMode.auto;
    _cancelOverrideTimer();
    notifyListeners();
  }

  @override
  void dispose() {
    _cancelOverrideTimer();
    super.dispose();
  }
}

extension on PumpCommand {
  PumpCommand copyWith({bool? confirmed}) {
    return PumpCommand(
      command: command,
      mode: mode,
      timestamp: timestamp,
      confirmed: confirmed ?? this.confirmed,
      responseTimeMs: responseTimeMs,
    );
  }
}