import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/nutrition.dart';
import '../../core/widgets/animated_number.dart';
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
    final healthAsync = ref.watch(todayHealthProvider);
    final averageAsync = ref.watch(sevenDayAverageProvider);
    final entries =
        ref.watch(todayEntriesProvider).value ?? const <MealEntry>[];
    final plan = ref.watch(fastingPlanProvider);
    final fasting = ref.watch(fastingStatusProvider);
    final demoHealth = ref.watch(healthDemoProvider);
    final now = ref.watch(nowProvider).value ?? DateTime.now();
    final weights = ref.watch(weightLogsProvider).value ?? const <WeightLog>[];
    final summaries =
        ref.watch(daySummariesProvider).value ?? const <DaySummary>[];

    if (profile == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.4));
    }

    final fallbackActive = (averageAsync.value ?? 0) > 0
        ? averageAsync.value!
        : NutritionMath.estimatedActiveCalories(profile.activityLevel);
    final health =
        healthAsync.value ??
        HealthSummary(activeCalories: fallbackActive, steps: 0, source: '估算');
    final bmr = NutritionMath.bmr(
      sex: profile.sex,
      weightKg: profile.weightKg,
      heightCm: profile.heightCm,
      age: NutritionMath.ageFromBirthYear(profile.birthYear),
    );
    final burn = bmr + health.activeCalories;
    final deficit = burn - totals.calories;
    final targetCalories = targets?.calories ?? 0;
    final remaining = targetCalories - totals.calories;
    final dayCount = DateTime.now().difference(profile.createdAt).inDays + 1;
    final meal = mealTypeForTime(now);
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
      final db = ref.read(databaseProvider);
      try {
        await db.addWeightLog(
          WeightLogsCompanion.insert(
            id: const Uuid().v4(),
            weightKg: value,
            loggedAt: DateTime.now(),
          ),
        );
        await db.updateProfileWeight(value);
      } catch (e) {
        if (!context.mounted) return;
        showAppSnack(context, '记录失败：$e', error: true);
        return;
      }
      if (!context.mounted) return;
      showAppSnack(context, '体重已记录 · ${value.toStringAsFixed(1)} kg');
    }

    return AppPageScaffold(
      title: _greeting(now),
      subtitle: formatDateCn(now),
      actions: [
        AppTag(
          label: '第 ${dayCount < 1 ? 1 : dayCount} 天',
          foreground: t.accentStrong,
          background: t.accentSoft,
          icon: Icons.eco_rounded,
        ),
      ],
      onRefresh: () async {
        ref.invalidate(todayHealthProvider);
        ref.invalidate(sevenDayAverageProvider);
        ref.invalidate(daySummariesProvider);
        ref.invalidate(weightLogsProvider);
        await ref.read(todayHealthProvider.future);
      },
      children: [
        if (demoHealth) ...[const _DemoLine(), SizedBox(height: t.space.gap)],
        StaggeredEntrance(
          index: 0,
          child: _EnergyCard(
            intake: totals.calories,
            remaining: remaining,
            targetCalories: targetCalories,
            burn: burn,
            bmr: bmr,
            activeCalories: health.activeCalories,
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
                    weights: weights,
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
                    deficit: deficit,
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: t.space.xxl),
        const StaggeredEntrance(index: 3, child: RecommendationCard()),
        SizedBox(height: t.space.xxl),
        StaggeredEntrance(
          index: 4,
          child: _AiCaptureCard(
            onTap: () => context.push(
              '/photo?meal=$meal'
              '&day=${Uri.encodeComponent(startOfDay(now).toIso8601String())}',
            ),
          ),
        ),
      ],
    );
  }
}
