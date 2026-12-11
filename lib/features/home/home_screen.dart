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
    final entries = ref.watch(todayEntriesProvider).value ?? const <MealEntry>[];
    final plan = ref.watch(fastingPlanProvider);
    final fasting = ref.watch(fastingStatusProvider);
    final now = ref.watch(nowProvider).value ?? DateTime.now();

    if (profile == null) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.mint),
      );
    }

    final fallbackActive =
        (averageAsync.value ?? 0) > 0
            ? averageAsync.value!
            : NutritionMath.estimatedActiveCalories(profile.activityLevel);
    final health = healthAsync.value ??
        HealthSummary(
          activeCalories: fallbackActive,
          steps: 0,
          source: '估算',
        );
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
    final progress =
        targetCalories > 0 ? totals.calories / targetCalories : 0.0;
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
          const SizedBox(height: 16),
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
          const SizedBox(height: 14),
          if (targets != null)
            _MacroCard(totals: totals, targets: targets)
          else
            const _NoTargetsCard(),
          const SizedBox(height: 14),
          const RecommendationCard(),
          const SizedBox(height: 14),
          _FastingCard(plan: plan, status: fasting, now: now),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () =>
                      context.push('/photo?meal=$meal'),
                  icon: const Icon(Icons.camera_alt_rounded, size: 19),
                  label: const Text('拍照记录'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    final day = Uri.encodeComponent(
                      startOfDay(now).toIso8601String(),
                    );
                    context.push('/add-food?meal=$meal&day=$day');
                  },
                  icon: const Icon(Icons.edit_rounded, size: 18),
                  label: const Text('手动添加'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _TodayEntriesCard(entries: entries, onOpenLog: onOpenLog),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.now, required this.dayCount});

  final DateTime now;
  final int dayCount;

  String get _greeting {
    if (now.hour < 11) return '早上好';
    if (now.hour < 14) return '中午好';
    if (now.hour < 18) return '下午好';
    return '晚上好';
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                formatDateCn(now),
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.muted,
                  letterSpacing: 0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '$_greeting，轻一点',
                style: const TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.7,
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: AppColors.mint.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: AppColors.mint.withValues(alpha: 0.24),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.eco_rounded, size: 14, color: AppColors.mint),
              const SizedBox(width: 5),
              Text(
                '第 $dayCount 天',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.mint,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.bmr,
    required this.activeCalories,
    required this.burn,
    required this.deficit,
    required this.intake,
    required this.remaining,
    required this.progress,
    required this.health,
    required this.loading,
  });

  final double bmr;
  final double activeCalories;
  final double burn;
  final double deficit;
  final double intake;
  final double remaining;
  final double progress;
  final HealthSummary health;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final positive = deficit >= 0;
    final accent = positive ? AppColors.mint : AppColors.orange;
    return GlassCard(
      radius: 30,
      tint: accent,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      child: Column(
        children: [
          Row(
            children: [
              const Text(
                '今日热量缺口',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
              const Spacer(),
              _SourcePill(
                source: health.source,
                stale: health.stale,
                loading: loading,
              ),
            ],
          ),
          const SizedBox(height: 10),
          DeficitRing(
            size: 198,
            progress: progress,
            color: accent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  positive ? '缺口' : '超出',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.muted,
                    letterSpacing: 1,
                  ),
                ),
                SizedBox(
                  width: 132,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${(positive ? deficit : -deficit).round()}',
                      style: TextStyle(
                        fontSize: 50,
                        height: 1.05,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -2,
                        color: accent,
                      ),
                    ),
                  ),
                ),
                const Text(
                  'kcal',
                  style: TextStyle(fontSize: 11, color: AppColors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: StatColumn(
                  label: '摄入',
                  value: '${intake.round()}',
                  unit: 'kcal',
                ),
              ),
              _divider(),
              Expanded(
                child: StatColumn(
                  label: '消耗',
                  value: '${burn.round()}',
                  unit: 'kcal',
                ),
              ),
              _divider(),
              Expanded(
                child: StatColumn(
                  label: '还可吃',
                  value: '${remaining < 0 ? 0 : remaining.round()}',
                  unit: 'kcal',
                  color: remaining < 0 ? AppColors.orange : AppColors.mint,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '基础代谢 ${bmr.round()} + 活动 ${activeCalories.round()} kcal · '
            '${health.stale ? '缓存数据' : health.source}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 10.5,
              color: AppColors.muted,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _divider() => Container(
        width: 1,
        height: 28,
        color: Colors.white.withValues(alpha: 0.10),
      );
}

class _SourcePill extends StatelessWidget {
  const _SourcePill({
    required this.source,
    required this.stale,
    required this.loading,
  });

  final String source;
  final bool stale;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final demo = source.contains('演示') || source.contains('估算');
    final color = demo ? AppColors.orange : AppColors.mint;
    final label = loading
        ? '同步中'
        : stale
            ? '缓存数据'
            : source;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _MacroCard extends StatelessWidget {
  const _MacroCard({required this.totals, required this.targets});

  final DayTotals totals;
  final MacroTargets targets;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      radius: 26,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '宏量目标',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                '目标 ${targets.calories} kcal',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          MacroProgressRow(
            label: '蛋白质',
            value: totals.proteinG,
            target: targets.proteinG,
            unit: 'g',
            color: AppColors.mint,
          ),
          MacroProgressRow(
            label: '脂肪',
            value: totals.fatG,
            target: targets.fatG,
            unit: 'g',
            color: AppColors.orange,
          ),
          MacroProgressRow(
            label: '碳水',
            value: totals.carbsG,
            target: targets.carbsG,
            unit: 'g',
            color: const Color(0xFF7FB2FF),
          ),
          MacroProgressRow(
            label: '钠',
            value: totals.sodiumMg,
            target: targets.sodiumMg.toDouble(),
            unit: 'mg',
            color: const Color(0xFFFF8FA3),
          ),
        ],
      ),
    );
  }
}

class _NoTargetsCard extends StatelessWidget {
  const _NoTargetsCard();

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      radius: 26,
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          const Icon(Icons.flag_rounded, color: AppColors.orange),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              '还没有每日目标，先去设置热量和宏量。',
              style: TextStyle(fontSize: 13, height: 1.45),
            ),
          ),
          TextButton(
            onPressed: () => context.push('/settings/targets'),
            child: const Text('去设置'),
          ),
        ],
      ),
    );
  }
}

class _FastingCard extends StatelessWidget {
  const _FastingCard({
    required this.plan,
    required this.status,
    required this.now,
  });

  final FastingPlan plan;
  final FastingStatus status;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final accent = !plan.enabled
        ? AppColors.muted
        : status.isEatingWindow
            ? AppColors.mint
            : AppColors.orange;
    final remaining = status.remaining(now);
    return GlassCard(
      radius: 26,
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          Row(
            children: [
              Icon(Icons.timelapse_rounded, size: 20, color: accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plan.enabled ? '轻断食 · ${plan.protocol}' : '三餐模式',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      plan.enabled
                          ? '${formatHour(plan.startHour)}–${formatHour(plan.endHour)} 进食'
                          : '轻断食未开启',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (plan.enabled)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: accent.withValues(alpha: 0.22)),
                  ),
                  child: Text(
                    status.label,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                )
              else
                TextButton(
                  onPressed: () => context.push('/settings/fasting'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.mint,
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('开启'),
                ),
            ],
          ),
          if (plan.enabled) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  status.isEatingWindow ? '进食窗口剩余' : '距离下次进食',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.muted,
                  ),
                ),
                const Spacer(),
                Text(
                  formatDuration(remaining),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            ProgressBar(value: status.progress(now), color: accent),
            const SizedBox(height: 8),
            Text(
              status.isEatingWindow
                  ? '可以正常吃饭，记得给下一餐留点空间。'
                  : '只喝水、无糖茶或黑咖啡；实在饿可以少量黄瓜或番茄。',
              style: const TextStyle(
                fontSize: 10.5,
                color: AppColors.muted,
                height: 1.45,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TodayEntriesCard extends StatelessWidget {
  const _TodayEntriesCard({required this.entries, required this.onOpenLog});

  final List<MealEntry> entries;
  final VoidCallback onOpenLog;

  @override
  Widget build(BuildContext context) {
    final latest = entries.reversed.take(3).toList();
    return GlassCard(
      radius: 26,
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          Row(
            children: [
              const Text(
                '今日记录',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              TextButton(
                onPressed: onOpenLog,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.mint,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text(entries.isEmpty ? '去记录' : '全部 ${entries.length} 条'),
              ),
            ],
          ),
          if (entries.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 4, bottom: 6),
              child: Row(
                children: [
                  Icon(
                    Icons.add_circle_outline_rounded,
                    size: 18,
                    color: AppColors.muted,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '还没有记录，先拍一张或手动添加。',
                      style: TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final entry in latest)
              Padding(
                padding: const EdgeInsets.only(top: 9),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: AppColors.mint.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        _mealIcon(entry.mealType),
                        size: 16,
                        color: AppColors.mint,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${mealTypeLabel(entry.mealType)} · ${formatTime(entry.eatenAt)}',
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '${entry.calories.round()} kcal',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  IconData _mealIcon(String mealType) => switch (mealType) {
        'breakfast' => Icons.free_breakfast_rounded,
        'lunch' => Icons.lunch_dining_rounded,
        'dinner' => Icons.dinner_dining_rounded,
        _ => Icons.cookie_rounded,
      };
}
