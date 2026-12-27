import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/models/period_report.dart';
import '../../core/providers.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/milestones.dart';
import '../../core/utils/nutrition.dart';
import '../../core/utils/streak.dart';
import '../../core/utils/weight_prediction.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_page_scaffold.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/weight_dialog.dart';

part 'widgets/deficit_trend_card.dart';
part 'widgets/milestone_widgets.dart';
part 'widgets/period_report_card.dart';
part 'widgets/trends_widgets.dart';
part 'widgets/weight_trend_card.dart';

class TrendsScreen extends ConsumerStatefulWidget {
  const TrendsScreen({super.key});

  @override
  ConsumerState<TrendsScreen> createState() => _TrendsScreenState();
}

class _TrendsScreenState extends ConsumerState<TrendsScreen> {
  static const _ranges = [7, 14, 30];
  int _range = 14;
  ReportPeriod _reportPeriod = ReportPeriod.week;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final profile = ref.watch(profileProvider).value;
    final activePlan = ref.watch(activePlanProvider).value;
    final now = ref.watch(clockProvider)();
    final summariesAsync = ref.watch(daySummariesProvider);
    final weightAsync = ref.watch(weightLogsProvider);
    final plannedDeficit = ref.watch(plannedDeficitProvider);
    final progress = ref.watch(weightGoalProgressProvider);
    final streak = ref.watch(logStreakProvider);
    final summaries = summariesAsync.value ?? const <DaySummary>[];
    final weights = weightAsync.value ?? const <WeightLog>[];
    final goalWeight = activePlan?.goalWeightKg ?? profile?.goalWeightKg;
    final planLogs = activePlan == null
        ? weights
        : weights
              .where(
                (weight) =>
                    !weight.loggedAt.isBefore(startOfDay(activePlan.startAt)),
              )
              .toList();

    final selectedSummaries = summaries.length > _range
        ? summaries.sublist(summaries.length - _range)
        : summaries;
    final cutoff = startOfDay(now).subtract(Duration(days: _range - 1));
    final selectedWeights = planLogs
        .where((weight) => !weight.loggedAt.isBefore(cutoff))
        .toList();
    final projection = projectWeight(
      logs: planLogs,
      goalWeightKg: goalWeight,
      now: now,
    );

    final logged = selectedSummaries
        .where((summary) => summary.isLogged)
        .toList();
    final avgIntake = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((summary) => summary.intake));
    final avgBurn = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((summary) => summary.burn));
    final avgDeficit = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((summary) => summary.deficit));

    return AppPageScaffold(
      title: '趋势',
      subtitle: '近 $_range 天 · 实际缺口 = 消耗 − 摄入',
      onRefresh: () async {
        ref.invalidate(daySummariesProvider);
        await ref.read(daySummariesProvider.future);
      },
      children: [
        AppSegmentedControl<int>(
          values: _ranges,
          selected: _range,
          labelOf: (range) => '$range 天',
          onChanged: (range) => setState(() => _range = range),
        ),
        SizedBox(height: t.space.gap),
        _PeriodReportCard(
          period: _reportPeriod,
          onPeriodChanged: (period) => setState(() => _reportPeriod = period),
        ),
        SizedBox(height: t.space.gap),
        _WeightTrendCard(
          weights: selectedWeights,
          projection: projection,
          goalWeight: goalWeight,
          onAddWeight: () => _addWeight(context, profile, planLogs),
        ),
        SizedBox(height: t.space.gap),
        _GoalMilestoneCard(progress: progress),
        SizedBox(height: t.space.gap),
        _StreakCard(streak: streak, now: now),
        SizedBox(height: t.space.gap),
        _DeficitTrendCard(
          summaries: selectedSummaries,
          averageDeficit: avgDeficit,
          averageBurn: avgBurn,
          rangeDays: _range,
          plannedDeficit: plannedDeficit,
        ),
        SizedBox(height: t.space.gap),
        _AverageRow(
          averageIntake: avgIntake,
          averageDeficit: avgDeficit,
          rangeDays: _range,
          plannedDeficit: plannedDeficit,
        ),
        SizedBox(height: t.space.gap),
        _TrendAdviceCard(rangeDays: _range),
      ],
    );
  }

  Future<void> _addWeight(
    BuildContext context,
    Profile? profile,
    List<WeightLog> weights,
  ) async {
    final initial = weights.isNotEmpty
        ? weights.last.weightKg
        : (profile?.weightKg ?? 70);
    final value = await showWeightDialog(context, initial: initial);
    if (value == null) return;
    if (value < 20 || value > 300) {
      if (!context.mounted) return;
      showAppSnack(context, '体重请在 20–300 kg 之间', error: true);
      return;
    }
    try {
      final newlyAchieved = await ref
          .read(weightLogServiceProvider)
          .logWeight(weightKg: value, profile: profile);
      if (!context.mounted) return;
      if (newlyAchieved.isNotEmpty) {
        final milestone = ([
          ...newlyAchieved,
        ]..sort((a, b) => a.percent.compareTo(b.percent))).last;
        final startWeight =
            ref.read(activePlanProvider).value?.startWeightKg ??
            (weights.isNotEmpty ? weights.first.weightKg : value);
        showAppSnack(
          context,
          formatWeightMilestoneCelebration(
            percent: milestone.percent,
            achievedWeightKg: milestone.achievedWeightKg,
            startWeightKg: startWeight,
          ),
        );
        return;
      }
      showAppSnack(context, '体重已记录 · ${value.toStringAsFixed(1)} kg');
    } catch (e) {
      if (!context.mounted) return;
      showAppSnack(context, '记录失败：$e', error: true);
    }
  }
}
