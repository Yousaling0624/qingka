import 'package:drift/drift.dart';

import '../db/app_database.dart';
import '../utils/milestones.dart';

class MilestoneSyncResult {
  const MilestoneSyncResult({required this.all, required this.newlyAchieved});

  final List<GoalMilestone> all;
  final List<GoalMilestone> newlyAchieved;

  bool get hasNew => newlyAchieved.isNotEmpty;
}

/// Reconciles persisted goal-progress milestones with the weight history.
class MilestoneService {
  MilestoneService(this.db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final DateTime Function() _clock;

  /// Records any weight milestone nodes newly reached by [logs].
  ///
  /// Existing records are kept (so achievement dates never regress) while a
  /// changed goal weight resets the weight track so progress restarts from the
  /// new target.
  Future<MilestoneSyncResult> syncWeightMilestones({
    required double goalWeightKg,
    required List<WeightLog> logs,
    double? startWeightKg,
    DateTime? now,
  }) async {
    final reference = now ?? _clock();
    final sorted =
        logs.where((log) => !log.loggedAt.isAfter(reference)).toList()
          ..sort((a, b) => a.loggedAt.compareTo(b.loggedAt));

    var existing = await db.getGoalMilestones();
    if (existing.any((row) => (row.goalWeightKg - goalWeightKg).abs() > 0.05)) {
      await db.deleteGoalMilestonesOfKind('weight');
      existing = const [];
    }
    if (sorted.isEmpty) {
      return MilestoneSyncResult(all: existing, newlyAchieved: const []);
    }

    final start = startWeightKg ?? sorted.first.weightKg;
    final existingIds = {for (final row in existing) row.id};
    final rows = <GoalMilestonesCompanion>[];
    final newIds = <String>{};
    for (final percent in weightMilestonePercents) {
      final id = weightMilestoneId(percent);
      if (existingIds.contains(id)) continue;
      final hit = firstWeightMilestoneReach(
        sortedLogs: sorted,
        startWeightKg: start,
        goalWeightKg: goalWeightKg,
        percent: percent,
      );
      if (hit == null) continue;
      rows.add(
        GoalMilestonesCompanion.insert(
          id: id,
          kind: const Value('weight'),
          percent: percent,
          label: weightMilestoneLabel(percent),
          targetWeightKg: weightMilestoneTargetWeight(
            startWeightKg: start,
            goalWeightKg: goalWeightKg,
            percent: percent,
          ),
          achievedWeightKg: hit.weightKg,
          goalWeightKg: goalWeightKg,
          achievedAt: hit.loggedAt,
        ),
      );
      newIds.add(id);
    }

    if (rows.isNotEmpty) await db.upsertGoalMilestones(rows);
    final all = await db.getGoalMilestones();
    return MilestoneSyncResult(
      all: all,
      newlyAchieved: all
          .where((row) => newIds.contains(row.id))
          .toList(growable: false),
    );
  }
}
