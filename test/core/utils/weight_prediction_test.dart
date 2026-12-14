import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/utils/weight_prediction.dart';

WeightLog _log(String id, DateTime at, double kg) =>
    WeightLog(id: id, weightKg: kg, loggedAt: at, note: '', createdAt: at);

void main() {
  final now = DateTime(2026, 12, 14, 9);

  test('needs at least three logs over three days for a rate', () {
    final projection = projectWeight(
      logs: [
        _log('1', now.subtract(const Duration(days: 6)), 80),
        _log('2', now.subtract(const Duration(days: 2)), 78.5),
      ],
      goalWeightKg: 75,
      now: now,
    );
    expect(projection.weeklyRateKg, isNull);
    expect(projection.hasEstimate, isFalse);
    expect(projection.latestWeightKg, 78.5);
    expect(projection.remainingKg, 3.5);
  });

  test('projects a future goal date from a steady downward trend', () {
    // Roughly 1.1 kg/week downward across 13 days.
    final projection = projectWeight(
      logs: [
        _log('1', now.subtract(const Duration(days: 14)), 78.0),
        _log('2', now.subtract(const Duration(days: 7)), 77.0),
        _log('3', now.subtract(const Duration(days: 1)), 76.0),
      ],
      goalWeightKg: 74.0,
      now: now,
    );
    expect(projection.weeklyRateKg, closeTo(-1.08, 0.05));
    expect(projection.directionMismatch, isFalse);
    expect(projection.estimatedDate, isNotNull);
    expect(projection.daysRemaining, greaterThan(0));
    expect(projection.estimatedDate!.isAfter(now), isTrue);
  });

  test('flat trend yields no estimate', () {
    final projection = projectWeight(
      logs: [
        _log('1', now.subtract(const Duration(days: 12)), 70),
        _log('2', now.subtract(const Duration(days: 6)), 70),
        _log('3', now.subtract(const Duration(days: 1)), 70),
      ],
      goalWeightKg: 65,
      now: now,
    );
    expect(projection.weeklyRateKg, isNull);
    expect(projection.hasEstimate, isFalse);
  });

  test('flags direction mismatch when trending away from goal', () {
    final projection = projectWeight(
      logs: [
        _log('1', now.subtract(const Duration(days: 14)), 70),
        _log('2', now.subtract(const Duration(days: 7)), 71),
        _log('3', now.subtract(const Duration(days: 1)), 72),
      ],
      goalWeightKg: 65,
      now: now,
    );
    expect(projection.directionMismatch, isTrue);
    expect(projection.hasEstimate, isFalse);
  });

  test('goal within 0.2 kg counts as achieved', () {
    final projection = projectWeight(
      logs: [_log('1', now.subtract(const Duration(days: 1)), 65.15)],
      goalWeightKg: 65,
      now: now,
    );
    expect(projection.achieved, isTrue);
    expect(projection.hasEstimate, isFalse);
  });

  test('future logs and old logs are ignored', () {
    final projection = projectWeight(
      logs: [
        _log('old1', now.subtract(const Duration(days: 30)), 90),
        _log('old2', now.subtract(const Duration(days: 25)), 89),
        _log('old3', now.subtract(const Duration(days: 20)), 88),
        _log('future', now.add(const Duration(days: 2)), 60),
      ],
      goalWeightKg: 65,
      now: now,
    );
    expect(projection.latestWeightKg, 88);
    expect(projection.weeklyRateKg, isNull);
  });

  test('formatWeeklyRate uses a signed one-decimal label', () {
    expect(formatWeeklyRate(-0.34), '-0.3');
    expect(formatWeeklyRate(0.26), '+0.3');
  });
}
