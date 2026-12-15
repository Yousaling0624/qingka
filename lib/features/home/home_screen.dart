import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/milestones.dart';
import '../../core/utils/nutrition.dart';
import '../../core/utils/weight_plan.dart';
import '../../core/widgets/animated_number.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_page_scaffold.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/weight_dialog.dart';
import 'widgets/recommendation_card.dart';

part 'widgets/home_widgets.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key, required this.onOpenLog});

  final VoidCallback onOpenLog;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider).value;
    final targets = ref.watch(macroTargetsProvider);
    final totals = ref.watch(dayTotalsProvider);
    final budget = ref.watch(dailyEnergyBudgetProvider);
    final entries =
        ref.watch(todayEntriesProvider).value ?? const <MealEntry>[];
    final plan = ref.watch(fastingPlanProvider);
    final fasting = ref.watch(fastingStatusProvider);
    final demoHealth = ref.watch(healthDemoProvider);
    final todayHealth = ref.watch(todayHealthProvider).value;
    final activitySource = !demoHealth && todayHealth?.fromNotification == true
        ? '通知'
        : null;
    // Hour-bucketed clock: the 20s fasting tick must not rebuild the whole
    // home screen while the hour (and therefore meal/day) has not changed.
    final now = ref.watch(clockHourProvider);
    final weights = ref.watch(weightLogsProvider).value ?? const <WeightLog>[];
    final activePlan = ref.watch(activePlanProvider).value;
    final summaries =
        ref.watch(daySummariesProvider).value ?? const <DaySummary>[];
    final dailyCopy = ref.watch(dailyCopyProvider);
    final streak = ref.watch(logStreakProvider);

    if (profile == null || budget == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.4));
    }

    final planLogs = activePlan == null
        ? weights
        : weights
              .where(
                (log) => !log.loggedAt.isBefore(startOfDay(activePlan.startAt)),
              )
              .toList();
    final bmr = budget.bmr;
    final activeCalories = budget.activeCalories;
    final actualDeficit = budget.actualDeficit;
    final targetCalories = budget.calorieBudget.round();
    final remaining = budget.remainingCalories;
    final plannedDeficit = budget.plannedDeficit;
    final dayCount = activePlan != null
        ? planDayNumber(activePlan.startAt, now)
        : now.difference(profile.createdAt).inDays + 1;
    final t = context.tokens;

    Future<void> addWeight() async {
      final initial = weights.isNotEmpty
          ? weights.last.weightKg
          : profile.weightKg;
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
              activePlan?.startWeightKg ??
              (planLogs.isNotEmpty ? planLogs.first.weightKg : value);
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

    return AppPageScaffold(
      title: dailyCopy.greeting,
      titleSuffix: dailyCopy.fromAi
          ? Icon(
              Icons.auto_awesome_rounded,
              size: AppFontSizes.s14,
              color: t.featureAi,
            )
          : null,
      subtitle: formatDateCn(now),
      subtitleSecondary: dailyCopy.tip,
      actions: [
        AppTag(
          label: streak.current > 1
              ? '连续 ${streak.current} 天'
              : '第 ${dayCount < 1 ? 1 : dayCount} 天',
          foreground: t.accentStrong,
          background: t.accentSoft,
          icon: streak.current > 1
              ? Icons.local_fire_department_rounded
              : Icons.eco_rounded,
        ),
      ],
      onRefresh: () async {
        ref.invalidate(notificationHealthStateProvider);
        ref.invalidate(todayHealthProvider);
        ref.invalidate(sevenDayAverageProvider);
        ref.invalidate(daySummariesProvider);
        ref.invalidate(weightLogsProvider);
        await ref.read(todayHealthProvider.future);
      },
      children: [
        if (demoHealth) ...[
          PressableScale(
            onTap: () => context.push('/settings/health'),
            child: const _DemoLine(),
          ),
          SizedBox(height: t.space.gap),
        ],
        StaggeredEntrance(
          index: 0,
          child: _EnergyCard(
            intake: totals.calories,
            remaining: remaining,
            targetCalories: targetCalories,
            bmr: bmr,
            activeCalories: activeCalories,
            activitySource: activitySource,
            plannedDeficit: plannedDeficit,
            targets: targets,
            totals: totals,
            onSetTarget: () => context.push('/settings/targets'),
          ),
        ),
        SizedBox(height: t.space.gap),
        StaggeredEntrance(
          index: 1,
          child: SizedBox(
            height: AppMetrics.halfCardHeight,
            child: Row(
              children: [
                Expanded(
                  child: _FastingHalfCard(
                    plan: plan,
                    status: fasting,
                    now: now,
                    onTap: () => context.push('/settings/fasting'),
                  ),
                ),
                SizedBox(width: t.space.gap),
                Expanded(
                  child: _WeightHalfCard(
                    weights: planLogs,
                    fallbackWeight: profile.weightKg,
                    onTap: addWeight,
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: t.space.gap),
        StaggeredEntrance(
          index: 2,
          child: SizedBox(
            height: AppMetrics.halfCardHeight,
            child: Row(
              children: [
                Expanded(
                  child: _TodayHalfCard(
                    entryCount: entries.length,
                    calories: totals.calories,
                    onTap: onOpenLog,
                  ),
                ),
                SizedBox(width: t.space.gap),
                Expanded(
                  child: _SevenDayHalfCard(
                    summaries: summaries,
                    deficit: actualDeficit,
                    plannedDeficit: plannedDeficit,
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: t.space.xxl),
        const StaggeredEntrance(index: 3, child: RecommendationCard()),
      ],
    );
  }
}
