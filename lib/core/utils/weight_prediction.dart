import '../db/app_database.dart';

/// Trend-based goal projection derived from recent weight logs.
class WeightProjection {
  const WeightProjection({
    required this.latestWeightKg,
    this.weeklyRateKg,
    this.estimatedDate,
    this.daysRemaining,
    this.remainingKg = 0,
    this.achieved = false,
    this.directionMismatch = false,
  });

  final double? latestWeightKg;

  /// Least-squares weekly change over the last 14 days. Null when there are
  /// fewer than 3 logs spanning 3+ days, or when the trend is essentially flat
  /// (|rate| < 0.1 kg/week).
  final double? weeklyRateKg;
  final DateTime? estimatedDate;
  final int? daysRemaining;

  /// Absolute distance from the latest weight to the goal.
  final double remainingKg;
  final bool achieved;

  /// True when the recent trend moves away from the goal.
  final bool directionMismatch;

  bool get hasEstimate => estimatedDate != null;

  bool get hasRate => weeklyRateKg != null;
}

/// Projects when [goalWeightKg] will be reached from [logs].
///
/// The rate is a least-squares fit over logs within 14 days of [now]; the goal
/// counts as reached within 0.2 kg. Estimates farther than 10 years out are
/// withheld as not meaningful.
WeightProjection projectWeight({
  required List<WeightLog> logs,
  double? goalWeightKg,
  DateTime? now,
}) {
  final reference = now ?? DateTime.now();
  final ordered = [...logs]..sort((a, b) => a.loggedAt.compareTo(b.loggedAt));
  WeightLog? latestLog;
  for (final log in ordered) {
    if (!log.loggedAt.isAfter(reference)) latestLog = log;
  }
  final latest = latestLog?.weightKg;

  final cutoff = reference.subtract(const Duration(days: 14));
  final window = ordered
      .where(
        (log) =>
            !log.loggedAt.isBefore(cutoff) && !log.loggedAt.isAfter(reference),
      )
      .toList(growable: false);

  double? weeklyRate;
  if (window.length >= 3) {
    final firstMs = window.first.loggedAt.millisecondsSinceEpoch;
    final xs = [
      for (final log in window)
        (log.loggedAt.millisecondsSinceEpoch - firstMs) /
            Duration.millisecondsPerDay,
    ];
    final spanDays = xs.last;
    if (spanDays >= 3) {
      final meanX = xs.reduce((a, b) => a + b) / xs.length;
      final meanY =
          window.fold<double>(0, (sum, log) => sum + log.weightKg) /
          window.length;
      var numerator = 0.0;
      var denominator = 0.0;
      for (var i = 0; i < window.length; i++) {
        final dx = xs[i] - meanX;
        numerator += dx * (window[i].weightKg - meanY);
        denominator += dx * dx;
      }
      if (denominator > 0) {
        final rate = numerator / denominator * 7;
        if (rate.isFinite && rate.abs() >= 0.1) weeklyRate = rate;
      }
    }
  }

  final goal = goalWeightKg;
  if (latest == null || goal == null) {
    return WeightProjection(latestWeightKg: latest, weeklyRateKg: weeklyRate);
  }

  final diff = goal - latest;
  final remaining = diff.abs();
  if (remaining <= 0.2) {
    return WeightProjection(
      latestWeightKg: latest,
      weeklyRateKg: weeklyRate,
      remainingKg: remaining,
      achieved: true,
    );
  }
  if (weeklyRate == null) {
    return WeightProjection(latestWeightKg: latest, remainingKg: remaining);
  }
  if (diff * weeklyRate <= 0) {
    return WeightProjection(
      latestWeightKg: latest,
      weeklyRateKg: weeklyRate,
      remainingKg: remaining,
      directionMismatch: true,
    );
  }
  final days = (diff / (weeklyRate / 7)).ceil();
  if (days <= 0 || days > 3650) {
    return WeightProjection(
      latestWeightKg: latest,
      weeklyRateKg: weeklyRate,
      remainingKg: remaining,
    );
  }
  final base = DateTime(reference.year, reference.month, reference.day);
  return WeightProjection(
    latestWeightKg: latest,
    weeklyRateKg: weeklyRate,
    estimatedDate: DateTime(base.year, base.month, base.day + days),
    daysRemaining: days,
    remainingKg: remaining,
  );
}

/// Signed weekly rate for display, e.g. `-0.3` / `+0.2`.
String formatWeeklyRate(double rate) {
  final sign = rate > 0 ? '+' : '-';
  return '$sign${rate.abs().toStringAsFixed(1)}';
}
