// Backend timestamps are zone-less UTC (Render clock). Verified live:
// a pump command sent at 20:40 PKT was stored as "...T15:40:29".
import 'package:flutter_test/flutter_test.dart';
import 'package:aquaflow_mobile/models/ml_prediction.dart';
import 'package:aquaflow_mobile/models/pump_command.dart';
import 'package:aquaflow_mobile/models/sensor_reading.dart';
import 'package:aquaflow_mobile/utils/server_time.dart';

void main() {
  test('zone-less timestamps are read as UTC and converted to local', () {
    final t = parseServerTime('2026-12-15T15:40:29')!;
    expect(t.isUtc, isFalse);
    expect(t.toUtc(), DateTime.utc(2026, 12, 15, 15, 40, 29));
    // Space separator and microseconds too
    expect(parseServerTime('2026-12-15 15:43:36.621832')!.toUtc(),
        DateTime.utc(2026, 12, 15, 15, 43, 36, 621, 832));
  });

  test('explicit zones are honoured', () {
    expect(parseServerTime('2026-12-15T20:40:29+05:00')!.toUtc(),
        DateTime.utc(2026, 12, 15, 15, 40, 29));
    expect(parseServerTime('2026-12-15T15:40:29Z')!.toUtc(),
        DateTime.utc(2026, 12, 15, 15, 40, 29));
  });

  test('empty or invalid values return null', () {
    expect(parseServerTime(null), isNull);
    expect(parseServerTime(''), isNull);
    expect(parseServerTime('not a date'), isNull);
  });

  test('models use the UTC rule (readings, predictions, commands)', () {
    final utc = DateTime.utc(2026, 12, 15, 15, 40, 29);
    final reading = SensorReading.fromJson({'id': 1, 'timestamp': '2026-12-15T15:40:29'});
    expect(reading.timestamp.toUtc(), utc);

    final cmd = PumpCommand.fromJson({'id': 1, 'command': 'OFF', 'timestamp': '2026-12-15T15:40:29'});
    expect(cmd.queuedAt.toUtc(), utc);
  });

  test('a fresh prediction is not reported as stale', () {
    // The live /predictions "updated" field is the current UTC time.
    final nowUtc = DateTime.now().toUtc();
    final zoneLess = nowUtc.toIso8601String().replaceFirst('Z', '');
    final p = MLPrediction.fromJson({'hours_until_empty': 2, 'updated': zoneLess});
    expect(DateTime.now().difference(p.generatedAt).inMinutes.abs(), lessThan(2));
  });
}
