import '../db/app_database.dart';

/// Which calendar day of [plan] [now] falls on. The start day counts as day 1.
int planDayNumber(DateTime startAt, DateTime now) {
  final start = DateTime.utc(startAt.year, startAt.month, startAt.day);
  final current = DateTime.utc(now.year, now.month, now.day);
  final diff = current.difference(start).inDays;
  return diff < 0 ? 1 : diff + 1;
}

/// Progress from start weight to goal weight, clamped to 0..1.
///
/// Works for both losing and gaining plans. When the goal equals the start
/// weight the plan counts as complete.
double planWeightProgress({
  required double startWeightKg,
  required double currentWeightKg,
  required double goalWeightKg,
}) {
  final delta = goalWeightKg - startWeightKg;
  if (delta.abs() <= 0.2) return 1;
  return ((currentWeightKg - startWeightKg) / delta).clamp(0.0, 1.0);
}

/// Estimated date the goal is reached at the plan's weekly rate, counting
/// from [now] and the current weight. Null when already within 0.2 kg of the
/// goal, when the rate is zero, or when the estimate is absurdly far away.
DateTime? estimatePlanTargetDate({
  required double currentWeightKg,
  required double goalWeightKg,
  required double weeklyRateKg,
  DateTime? now,
}) {
  final remaining = (goalWeightKg - currentWeightKg).abs();
  if (remaining <= 0.2) return null;
  final rate = weeklyRateKg.abs();
  if (!rate.isFinite || rate <= 0) return null;
  final days = (remaining / (rate / 7)).ceil();
  if (days <= 0 || days > 3650) return null;
  final reference = now ?? DateTime.now();
  final base = DateTime(reference.year, reference.month, reference.day);
  return DateTime(base.year, base.month, base.day + days);
}

/// Date-only label used by plan cards, e.g. `2026/1/15`.
String formatPlanDate(DateTime date) =>
    '${date.year}/${date.month}/${date.day}';

/// Latest weight relevant to [plan]: the last log on/after the plan start day,
/// falling back to the profile weight and then the plan's own start weight.
double currentPlanWeight({
  required WeightPlan plan,
  required List<WeightLog> logs,
  double? fallbackWeightKg,
}) {
  final start = DateTime(
    plan.startAt.year,
    plan.startAt.month,
    plan.startAt.day,
  );
  WeightLog? latest;
  for (final log in logs) {
    if (log.loggedAt.isBefore(start)) continue;
    if (latest == null || !log.loggedAt.isBefore(latest.loggedAt)) {
      latest = log;
    }
  }
  return latest?.weightKg ?? fallbackWeightKg ?? plan.startWeightKg;
}
