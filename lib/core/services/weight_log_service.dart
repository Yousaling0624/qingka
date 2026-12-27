import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import '../utils/dates.dart';
import 'milestone_service.dart';

/// Single write path for logging a weight so profile weight and goal
/// milestones stay in sync from every entry point (home and trends).
class WeightLogService {
  WeightLogService(this.db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final DateTime Function() _clock;

  /// Adds a weight log, updates the profile weight and syncs milestones.
  /// Returns milestones unlocked by this entry (empty when none).
  ///
  /// When an active weight-loss plan exists, milestones are scoped to the
  /// plan's start weight and logs since its start day so resetting/starting a
  /// plan restarts progress.
  Future<List<GoalMilestone>> logWeight({
    required double weightKg,
    required Profile? profile,
    DateTime? at,
  }) async {
    await db.addWeightLog(
      WeightLogsCompanion.insert(
        id: const Uuid().v4(),
        weightKg: weightKg,
        loggedAt: at ?? _clock(),
      ),
    );
    if (profile == null) return const [];
    await db.updateProfileWeight(weightKg);
    final plan = await db.getActivePlan();
    final allLogs = await db.getWeightLogs();
    final logs = plan == null
        ? allLogs
        : allLogs.where((log) {
            final start = startOfDay(plan.startAt);
            return !log.loggedAt.isBefore(start);
          }).toList();
    final result = await MilestoneService(db, clock: _clock)
        .syncWeightMilestones(
          goalWeightKg: plan?.goalWeightKg ?? profile.goalWeightKg,
          startWeightKg: plan?.startWeightKg,
          logs: logs,
        );
    return result.newlyAchieved;
  }
}
