import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import 'milestone_service.dart';

/// Single write path for logging a weight so profile weight and goal
/// milestones stay in sync from every entry point (home and trends).
class WeightLogService {
  WeightLogService(this.db);

  final AppDatabase db;

  /// Adds a weight log, updates the profile weight and syncs milestones.
  /// Returns milestones unlocked by this entry (empty when none).
  Future<List<GoalMilestone>> logWeight({
    required double weightKg,
    required Profile? profile,
    DateTime? at,
  }) async {
    await db.addWeightLog(
      WeightLogsCompanion.insert(
        id: const Uuid().v4(),
        weightKg: weightKg,
        loggedAt: at ?? DateTime.now(),
      ),
    );
    if (profile == null) return const [];
    await db.updateProfileWeight(weightKg);
    final logs = await db.getWeightLogs();
    final result = await MilestoneService(db)
        .syncWeightMilestones(goalWeightKg: profile.goalWeightKg, logs: logs);
    return result.newlyAchieved;
  }
}
