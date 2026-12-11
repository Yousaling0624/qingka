import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/nutrition.dart';
import '../../core/widgets/common.dart';
import 'widgets/deficit_ring.dart';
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
    final now = ref.watch(nowProvider).value ?? DateTime.now();

    if (profile == null) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.mint),
      );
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
    final progress = targetCalories > 0
        ? totals.calories / targetCalories
        : 0.0;
    final meal = mealTypeForTime(now);
    final dayCount = DateTime.now().difference(profile.createdAt).inDays + 1;

    return RefreshIndicator(
      color: AppColors.mint,
      backgroundColor: AppColors.surface,
      onRefresh: () async {
        ref.invalidate(todayHealthProvider);
        ref.invalidate(sevenDayAverageProvider);
        ref.invalidate(daySummariesProvider);
        await ref.read(todayHealthProvider.future);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: pagePadding,
        children: [
          _TopBar(now: now, dayCount: dayCount < 1 ? 1 : dayCount),
          const SizedBox(height: AppSpacing.s16),
          _HeroCard(
            bmr: bmr,
            activeCalories: health.activeCalories,
            burn: burn,
            deficit: deficit,
            intake: totals.calories,
            remaining: remaining,
            progress: progress,
            health: health,
            loading: healthAsync.isLoading,
          ),
          const SizedBox(height: AppSpacing.s14),
          if (targets != null)
            _MacroCard(totals: totals, targets: targets)
          else
            const _NoTargetsCard(),
          const SizedBox(height: AppSpacing.s14),
          const RecommendationCard(),
          const SizedBox(height: AppSpacing.s14),
          _FastingCard(plan: plan, status: fasting, now: now),
          const SizedBox(height: AppSpacing.s16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => context.push(
                    '/photo?meal=$meal&day=${Uri.encodeComponent(startOfDay(now).toIso8601String())}',
                  ),
                  icon: const Icon(Icons.camera_alt_rounded, size: 19),
                  label: const Text('拍照记录'),
                ),
              ),
              const SizedBox(width: AppSpacing.s10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => context.push(
                    '/add-food?meal=$meal&day=${Uri.encodeComponent(startOfDay(now).toIso8601String())}',
                  ),
                  icon: const Icon(Icons.edit_rounded, size: 18),
                  label: const Text('手动添加'),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s18),
          _TodayEntriesCard(entries: entries, onOpenLog: onOpenLog),
        ],
      ),
    );
  }
}
