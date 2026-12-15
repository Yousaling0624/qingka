import '../db/app_database.dart';

/// Milestone nodes shown along the weight-goal progress track.
const List<int> weightMilestonePercents = [25, 50, 75, 100];

/// Same tolerance used by goal projection so a log counts as reaching the goal
/// within 0.2 kg.
const double weightMilestoneToleranceKg = 0.2;

String weightMilestoneId(int percent) => 'weight-$percent';

String weightMilestoneLabel(int percent) => percent >= 100 ? '目标' : '$percent%';

/// Absolute weight corresponding to [percent] of the way from the starting
/// weight to [goalWeightKg]. Works for both losing and gaining goals.
double weightMilestoneTargetWeight({
  required double startWeightKg,
  required double goalWeightKg,
  required int percent,
}) => startWeightKg + (goalWeightKg - startWeightKg) * (percent / 100);

class WeightMilestoneNode {
  const WeightMilestoneNode({
    required this.percent,
    required this.label,
    required this.targetWeightKg,
    this.achievedAt,
    this.achievedWeightKg,
  });

  final int percent;
  final String label;
  final double targetWeightKg;
  final DateTime? achievedAt;
  final double? achievedWeightKg;

  bool get achieved => achievedAt != null;

  String get id => weightMilestoneId(percent);
}

/// First log (in chronological order) that reaches the node for [percent].
///
/// A losing goal is reached when the weight is at or below the target (within
/// [weightMilestoneToleranceKg]); a gaining goal when at or above it.
WeightLog? firstWeightMilestoneReach({
  required List<WeightLog> sortedLogs,
  required double startWeightKg,
  required double goalWeightKg,
  required int percent,
}) {
  if (sortedLogs.isEmpty) return null;
  if ((goalWeightKg - startWeightKg).abs() <= weightMilestoneToleranceKg) {
    return sortedLogs.first;
  }
  final target = weightMilestoneTargetWeight(
    startWeightKg: startWeightKg,
    goalWeightKg: goalWeightKg,
    percent: percent,
  );
  final losing = goalWeightKg < startWeightKg;
  for (final log in sortedLogs) {
    final remaining = losing ? log.weightKg - target : target - log.weightKg;
    if (remaining <= weightMilestoneToleranceKg) return log;
  }
  return null;
}

class WeightGoalProgress {
  const WeightGoalProgress({
    this.goalWeightKg,
    this.startWeightKg,
    this.currentWeightKg,
    this.progress = 0,
    this.milestones = const [],
  });

  final double? goalWeightKg;
  final double? startWeightKg;
  final double? currentWeightKg;

  /// Current progress toward the goal, clamped to 0..1.
  final double progress;
  final List<WeightMilestoneNode> milestones;

  bool get hasGoal =>
      goalWeightKg != null && startWeightKg != null && currentWeightKg != null;

  int get percent => (progress * 100).round();

  bool get goalReached => hasGoal && percent >= 100;

  double? get remainingKg {
    final goal = goalWeightKg;
    final current = currentWeightKg;
    if (goal == null || current == null) return null;
    final remaining = (goal - current).abs();
    return remaining <= weightMilestoneToleranceKg ? 0 : remaining;
  }

  int get achievedCount => milestones.where((node) => node.achieved).length;

  WeightMilestoneNode? get nextMilestone {
    for (final node in milestones) {
      if (!node.achieved) return node;
    }
    return null;
  }
}

/// Derives goal progress and unlocked milestone nodes from weight history.
///
/// Persisted [stored] records win over recomputation so a node keeps its
/// first-achieved date even after a rebound or log cleanup.
WeightGoalProgress buildWeightGoalProgress({
  required List<WeightLog> logs,
  required double? goalWeightKg,
  double? fallbackWeightKg,
  double? startWeightKg,
  List<GoalMilestone> stored = const [],
  DateTime? now,
}) {
  final reference = now ?? DateTime.now();
  final sorted = logs.where((log) => !log.loggedAt.isAfter(reference)).toList()
    ..sort((a, b) => a.loggedAt.compareTo(b.loggedAt));
  final start =
      startWeightKg ??
      (sorted.isNotEmpty ? sorted.first.weightKg : fallbackWeightKg);
  final current = sorted.isNotEmpty ? sorted.last.weightKg : fallbackWeightKg;
  final goal = goalWeightKg;
  if (goal == null || start == null || current == null) {
    return WeightGoalProgress(
      goalWeightKg: goal,
      startWeightKg: start,
      currentWeightKg: current,
    );
  }

  final storedById = <String, GoalMilestone>{
    for (final row in stored)
      if ((row.goalWeightKg - goal).abs() <= 0.05) row.id: row,
  };

  final milestones = <WeightMilestoneNode>[];
  for (final percent in weightMilestonePercents) {
    final id = weightMilestoneId(percent);
    final target = weightMilestoneTargetWeight(
      startWeightKg: start,
      goalWeightKg: goal,
      percent: percent,
    );
    final record = storedById[id];
    if (record != null) {
      milestones.add(
        WeightMilestoneNode(
          percent: percent,
          label: weightMilestoneLabel(percent),
          targetWeightKg: target,
          achievedAt: record.achievedAt,
          achievedWeightKg: record.achievedWeightKg,
        ),
      );
      continue;
    }
    final hit = firstWeightMilestoneReach(
      sortedLogs: sorted,
      startWeightKg: start,
      goalWeightKg: goal,
      percent: percent,
    );
    milestones.add(
      WeightMilestoneNode(
        percent: percent,
        label: weightMilestoneLabel(percent),
        targetWeightKg: target,
        achievedAt: hit?.loggedAt,
        achievedWeightKg: hit?.weightKg,
      ),
    );
  }

  final double progress;
  final delta = goal - start;
  if (delta.abs() <= weightMilestoneToleranceKg) {
    progress = 1;
  } else {
    var value = ((current - start) / delta).clamp(0.0, 1.0).toDouble();
    if ((goal - current).abs() <= weightMilestoneToleranceKg) value = 1;
    progress = value;
  }

  return WeightGoalProgress(
    goalWeightKg: goal,
    startWeightKg: start,
    currentWeightKg: current,
    progress: progress,
    milestones: milestones,
  );
}

/// Short celebration line shown after logging a weight that unlocks a node.
String formatWeightMilestoneCelebration({
  required int percent,
  required double achievedWeightKg,
  required double startWeightKg,
}) {
  final change = achievedWeightKg - startWeightKg;
  final delta = change <= 0
      ? '已减 ${change.abs().toStringAsFixed(1)} kg'
      : '已增 ${change.abs().toStringAsFixed(1)} kg';
  if (percent >= 100) return '达成目标体重！$delta';
  return '达成里程碑 $percent% · $delta';
}
