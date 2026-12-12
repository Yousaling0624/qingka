import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/nutrition.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/calorie_ring_card.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/demo_banner.dart';
import '../../core/widgets/fasting_card.dart';
import '../../core/widgets/macro_bar.dart';
import '../../core/widgets/meal_summary_list.dart';
import 'widgets/recommendation_card.dart';

part 'widgets/home_widgets.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key, required this.onOpenLog});

  final VoidCallback onOpenLog;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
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
    final day = Uri.encodeComponent(startOfDay(now).toIso8601String());

    return RefreshIndicator(
      color: t.accentStrong,
      backgroundColor: t.card,
      onRefresh: () async {
        ref.invalidate(todayHealthProvider);
        ref.invalidate(sevenDayAverageProvider);
        ref.invalidate(daySummariesProvider);
        await ref.read(todayHealthProvider.future);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: pagePaddingFor(context),
        children: [
          _TopBar(now: now, dayCount: dayCount < 1 ? 1 : dayCount),
          SizedBox(height: t.space.md),
          if (demoHealth) ...[const DemoBanner(), SizedBox(height: t.space.md)],
          CalorieRingCard(
            intake: totals.calories,
            burn: burn,
            deficit: deficit,
            remaining: remaining,
            targetCalories: targetCalories,
            bmr: bmr,
            activeCalories: health.activeCalories,
            onSetTarget: () => context.push('/settings/targets'),
          ),
          SizedBox(height: t.space.gap),
          if (targets != null)
            _MacroCard(
              totals: totals,
              targets: targets,
              hasEntries: entries.isNotEmpty,
            )
          else
            const _NoTargetsCard(),
          SizedBox(height: t.space.gap),
          const RecommendationCard(),
          SizedBox(height: t.space.gap),
          FastingCard(
            plan: plan,
            status: fasting,
            now: now,
            onOpenSettings: () => context.push('/settings/fasting'),
          ),
          SizedBox(height: t.space.gap),
          if (entries.isEmpty)
            AppCard(
              child: EmptyState(
                icon: Icons.photo_camera_outlined,
                title: '拍一张，开始今天的记录',
                message: '照片识别或手动输入，第一餐只要半分钟。',
                action: FilledButton.tonalIcon(
                  onPressed: () => context.push('/photo?meal=$meal&day=$day'),
                  icon: const Icon(Icons.photo_camera_rounded, size: 18),
                  label: const Text('拍照记录'),
                ),
              ),
            )
          else
            MealSummaryList(
              entries: entries,
              onOpenAll: onOpenLog,
              onMealTap: (_) => onOpenLog(),
            ),
        ],
      ),
    );
  }
}
