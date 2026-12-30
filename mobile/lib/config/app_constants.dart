// lib/config/app_constants.dart
// All business logic thresholds, refresh intervals, and label/color helpers.
// NEVER hardcode threshold numbers in UI files — always import from here.

import 'package:flutter/material.dart';
import 'theme_config.dart';

class AquaFlowConstants {

  // ── Water Level Thresholds (percentage 0–100)
  static const double pumpAutoOnLevel    = 20.0;
  static const double pumpAutoOffLevel   = 85.0; // aligned with the backend operating envelope
  static const double criticalLowLevel   = 15.0;
  static const double warningLowLevel    = 25.0;

  // ── TDS Thresholds (ppm)
  static const double tdsSafeMax         = 300.0;
  static const double tdsAlertThreshold  = 450.0; // deterministic safety envelope limit
  static const double tdsPumpOffPpm      = 800.0;

  // ── Turbidity Thresholds (NTU)
  static const double turbidityClear     = 2.0;
  static const double turbidityOk        = 5.0;
  static const double turbidityAlert     = 5.0;  // deterministic safety envelope limit

  // ── Water Temperature Thresholds (Celsius)
  static const double tempColdBelow      = 15.0;
  static const double tempNormalMin      = 15.0;
  static const double tempNormalMax      = 35.0;
  static const double tempWarmAbove      = 35.0;
  static const double tempHotAbove       = 45.0;

  // ── Refresh Intervals (seconds)
  static const int dashboardRefreshSec     = 5;
  static const int qualityRefreshSec       = 30;
  static const int commandPollSec          = 2; // checks never overlap; ~3 s per check
  static const int commandTimeoutSec       = 60;
  static const int commandPostTimeoutSec   = 30;
  static const int commandCooldownSec      = 2;
  static const int deviceOnlineThresholdSec = 90;

  // ── TDS Label & Color
  static String getTdsLabel(double ppm) {
    if (ppm < 300) return 'Safe';
    if (ppm < 450) return 'Moderate';
    if (ppm < 800) return 'High';
    return 'Critical';
  }

  static Color getTdsColor(double ppm) {
    if (ppm < 300) return AquaFlowColors.safeGreen;
    if (ppm < 450) return AquaFlowColors.warningOrange;
    return AquaFlowColors.dangerRed;
  }

  // ── Turbidity Label & Color
  static String getTurbidityLabel(double ntu) {
    if (ntu < 2)  return 'Crystal Clear';
    if (ntu < 5)  return 'Clear';
    if (ntu < 10) return 'Cloudy';
    return 'Turbid';
  }

  static Color getTurbidityColor(double ntu) {
    if (ntu < 5)  return AquaFlowColors.safeGreen;
    if (ntu < 10) return AquaFlowColors.warningOrange;
    return AquaFlowColors.dangerRed;
  }

  // ── Temperature Label & Color
  static String getTemperatureLabel(double celsius) {
    if (celsius < 15.0) return 'Cold';
    if (celsius < 35.0) return 'Normal';
    if (celsius < 45.0) return 'Warm';
    return 'Hot';
  }

  static Color getTemperatureColor(double celsius) {
    if (celsius < 15.0) return AquaFlowColors.primaryTeal;
    if (celsius < 35.0) return AquaFlowColors.safeGreen;
    if (celsius < 45.0) return AquaFlowColors.warningOrange;
    return AquaFlowColors.dangerRed;
  }

  // ── Quality Score Color
  static Color getQualityScoreColor(int score) {
    if (score >= 80) return AquaFlowColors.safeGreen;
    if (score >= 60) return AquaFlowColors.warningOrange;
    return AquaFlowColors.dangerRed;
  }

  // ── Water Level Color (for gauge arc)
  static Color getLevelColor(double percent) {
    if (percent > 50) return AquaFlowColors.safeGreen;
    if (percent > 25) return AquaFlowColors.warningOrange;
    return AquaFlowColors.dangerRed;
  }

  // ── Overall Water Safety Banner
  static bool isWaterSafe(double tdsPpm, double turbidityNtu) {
    return tdsPpm < tdsAlertThreshold && turbidityNtu < turbidityAlert;
  }

  static bool isWaterWarning(double tdsPpm, double turbidityNtu) {
    return (tdsPpm >= tdsAlertThreshold && tdsPpm < tdsPumpOffPpm) ||
           (turbidityNtu >= turbidityOk && turbidityNtu < turbidityAlert);
  }

  static bool isWaterUnsafe(double tdsPpm, double turbidityNtu) {
    return tdsPpm >= tdsPumpOffPpm || turbidityNtu >= turbidityAlert;
  }

  // ── ML Prediction Countdown Color
  static Color getCountdownColor(double hoursUntilEmpty) {
    if (hoursUntilEmpty > 6)  return AquaFlowColors.textPrimary;
    if (hoursUntilEmpty > 2)  return AquaFlowColors.warningOrange;
    return AquaFlowColors.dangerRed;
  }

  // ── Predictions Staleness Check
  static bool arePredictionsStale(DateTime generatedAt) {
    return DateTime.now().difference(generatedAt).inMinutes > 60;
  }
}
