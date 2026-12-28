enum WaterQualityStatus { safe, caution, unsafe }

class QualityAssessment {
  final int score; // 0-100
  final WaterQualityStatus status;
  final String label;
  final double tds;
  final double turbidity;
  final DateTime timestamp;

  QualityAssessment({
    required this.score,
    required this.status,
    required this.label,
    required this.tds,
    required this.turbidity,
    required this.timestamp,
  });

  factory QualityAssessment.fromSensorData({
    required double tds,
    required double turbidity,
  }) {
    int score = _calculateScore(tds, turbidity);
    WaterQualityStatus status = _determineStatus(tds, turbidity);
    String label = _getLabel(status, score);

    return QualityAssessment(
      score: score,
      status: status,
      label: label,
      tds: tds,
      turbidity: turbidity,
      timestamp: DateTime.now(),
    );
  }

  static int _calculateScore(double tds, double turbidity) {
    int score = 100;

    // TDS penalty
    if (tds > 500) {
      score -= 30;
    } else if (tds > 300) score -= 15;
    else if (tds > 200) score -= 5;

    // Turbidity penalty
    if (turbidity > 10) {
      score -= 30;
    } else if (turbidity > 5) score -= 15;
    else if (turbidity > 1) score -= 5;

    return score.clamp(0, 100);
  }

  static WaterQualityStatus _determineStatus(double tds, double turbidity) {
    if (tds > 800 || turbidity > 15) return WaterQualityStatus.unsafe;
    if (tds > 500 || turbidity > 10) return WaterQualityStatus.caution;
    return WaterQualityStatus.safe;
  }

  static String _getLabel(WaterQualityStatus status, int score) {
    switch (status) {
      case WaterQualityStatus.safe:
        if (score >= 90) return 'EXCELLENT';
        if (score >= 70) return 'GOOD';
        return 'FAIR';
      case WaterQualityStatus.caution:
        return 'CAUTION';
      case WaterQualityStatus.unsafe:
        return 'UNSAFE';
    }
  }
}