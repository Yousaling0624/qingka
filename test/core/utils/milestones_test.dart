import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/utils/milestones.dart';

WeightLog _log(String id, double weightKg, DateTime at) => WeightLog(
  id: id,
  weightKg: weightKg,
  loggedAt: at,
  note: '',
  createdAt: at,
);

GoalMilestone _stored({
  required int percent,
  required DateTime achievedAt,
  required double achievedWeightKg,
  double goalWeightKg = 70,
}) => GoalMilestone(
  id: weightMilestoneId(percent),
  kind: 'weight',
  percent: percent,
  label: weightMilestoneLabel(percent),
  targetWeightKg: weightMilestoneTargetWeight(
    startWeightKg: 80,
    goalWeightKg: goalWeightKg,
    percent: percent,
  ),
  achievedWeightKg: achievedWeightKg,
  goalWeightKg: goalWeightKg,
  achievedAt: achievedAt,
  createdAt: achievedAt,
);

void main() {
  DateTime day(int offset) => DateTime(2026, 1, 1 + offset, 8);

  group('milestones', () {
    test('losing goal unlocks nodes as weight crosses each threshold', () {
      final logs = [
        _log('a', 80, day(0)),
        _log('b', 77.4, day(2)), // 25% target 77.5
        _log('c', 75, day(5)), // 50% target 75
        _log('d', 72.4, day(9)), // 75% target 72.5
        _log('e', 69.9, day(12)), // goal 70
      ];

      final progress = buildWeightGoalProgress(
        logs: logs,
        goalWeightKg: 70,
        now: day(20),
      );

      expect(progress.hasGoal, isTrue);
      expect(progress.progress, 1);
      expect(progress.percent, 100);
      expect(progress.goalReached, isTrue);
      expect(progress.remainingKg, 0);
      expect(progress.achievedCount, 4);
      expect(progress.milestones.map((node) => node.percent), [
        25,
        50,
        75,
        100,
      ]);
      expect(progress.milestones[0].achievedAt, day(2));
      expect(progress.milestones[0].achievedWeightKg, 77.4);
      expect(progress.milestones[1].achievedAt, day(5));
      expect(progress.milestones[2].achievedAt, day(9));
      expect(progress.milestones[3].achievedAt, day(12));
    });

    test('gaining goal counts upward movement as progress', () {
      final logs = [
        _log('a', 50, day(0)),
        _log('b', 52.5, day(1)), // 25% of 50 -> 60
        _log('c', 55, day(2)), // 50%
      ];

      final progress = buildWeightGoalProgress(
        logs: logs,
        goalWeightKg: 60,
        now: day(10),
      );

      expect(progress.progress, closeTo(0.5, 0.001));
      expect(progress.achievedCount, 2);
      expect(progress.milestones[0].achieved, isTrue);
      expect(progress.milestones[1].achieved, isTrue);
      expect(progress.milestones[2].achieved, isFalse);
    });

    test('rebound keeps unlocked nodes from first achievement', () {
      final logs = [
        _log('a', 80, day(0)),
        _log('b', 74, day(1)), // unlocked 25% and 50%
        _log('c', 79, day(2)), // rebounded
      ];

      final progress = buildWeightGoalProgress(
        logs: logs,
        goalWeightKg: 70,
        now: day(10),
      );

      expect(progress.progress, closeTo(0.1, 0.001));
      expect(progress.achievedCount, 2);
      expect(progress.milestones[1].achievedAt, day(1));
      expect(progress.milestones[1].achievedWeightKg, 74);
      expect(progress.nextMilestone?.percent, 75);
    });

    test('stored records win over recomputation for achievement dates', () {
      final storedAt = day(7);
      final progress = buildWeightGoalProgress(
        logs: [_log('a', 80, day(0)), _log('b', 74, day(1))],
        goalWeightKg: 70,
        stored: [
          _stored(percent: 50, achievedAt: storedAt, achievedWeightKg: 74.8),
        ],
        now: day(10),
      );

      expect(progress.milestones[1].achievedAt, storedAt);
      expect(progress.milestones[1].achievedWeightKg, 74.8);
    });

    test('stored records for an old goal are ignored', () {
      final progress = buildWeightGoalProgress(
        logs: [_log('a', 80, day(0)), _log('b', 74, day(1))],
        goalWeightKg: 70,
        stored: [
          _stored(
            percent: 25,
            achievedAt: day(1),
            achievedWeightKg: 77,
            goalWeightKg: 60,
          ),
        ],
        now: day(10),
      );

      // Recomputed from the logs (80 -> 70): 25% at 77.5 is reached by 74.
      expect(progress.milestones[0].achievedAt, day(1));
      expect(progress.milestones[0].achievedWeightKg, 74);
    });

    test('falls back to profile weight before any logs exist', () {
      final progress = buildWeightGoalProgress(
        logs: const [],
        goalWeightKg: 70,
        fallbackWeightKg: 80,
        now: day(0),
      );

      expect(progress.hasGoal, isTrue);
      expect(progress.progress, 0);
      expect(progress.achievedCount, 0);
      expect(progress.remainingKg, 10);
      expect(progress.milestones.first.targetWeightKg, 77.5);
    });

    test('missing goal yields an empty progress state', () {
      final progress = buildWeightGoalProgress(
        logs: [_log('a', 80, day(0))],
        goalWeightKg: null,
        now: day(5),
      );

      expect(progress.hasGoal, isFalse);
      expect(progress.milestones, isEmpty);
    });

    test('celebration text distinguishes progress nodes and goal', () {
      expect(
        formatWeightMilestoneCelebration(
          percent: 25,
          achievedWeightKg: 72.5,
          startWeightKg: 80,
        ),
        '达成里程碑 25% · 已减 7.5 kg',
      );
      expect(
        formatWeightMilestoneCelebration(
          percent: 100,
          achievedWeightKg: 70,
          startWeightKg: 80,
        ),
        '达成目标体重！已减 10.0 kg',
      );
    });
  });
}
