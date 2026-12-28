import '../models/quality_assessment.dart';

class QualityCalculator {
  static int calculateScore(double tds, double turbidity) {
    int score = 100;

    // TDS penalty
    if (tds > 800) {
      score -= 40;
    } else if (tds > 500) {
      score -= 30;
    } else if (tds > 300) {
      score -= 15;
    } else if (tds > 200) {
      score -= 5;
    }

    // Turbidity penalty
    if (turbidity > 15) {
      score -= 30;
    } else if (turbidity > 10) {
      score -= 25;
    } else if (turbidity > 5) {
      score -= 15;
    } else if (turbidity > 1) {
      score -= 5;
    }

    return score.clamp(0, 100);
  }

  static WaterQualityStatus determineStatus(double tds, double turbidity) {
    if (tds > 800 || turbidity > 15) {
      return WaterQualityStatus.unsafe;
    }
    if (tds > 500 || turbidity > 10) {
      return WaterQualityStatus.caution;
    }
    return WaterQualityStatus.safe;
  }

  static QualityAssessment assess(double tds, double turbidity) {
    return QualityAssessment.fromSensorData(tds: tds, turbidity: turbidity);
  }

  static bool isWithinSafeLimits(double tds, double turbidity) {
    return tds <= 500 && turbidity <= 10;
  }
}