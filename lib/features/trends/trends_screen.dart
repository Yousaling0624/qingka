import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/nutrition.dart';
import '../../core/widgets/common.dart';

part 'widgets/trends_widgets.dart';

class TrendsScreen extends ConsumerWidget {
  const TrendsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider).value;
    final summariesAsync = ref.watch(daySummariesProvider);
    final weightAsync = ref.watch(weightLogsProvider);
    final summaries = summariesAsync.value ?? const <DaySummary>[];
    final weights = weightAsync.value ?? const <WeightLog>[];
    final logged = summaries.where((s) => s.intake > 0).toList();

    final avgIntake = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((s) => s.intake));
    final avgBurn = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((s) => s.burn));
    final avgDeficit = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((s) => s.deficit));

    return RefreshIndicator(
      color: AppColors.mint,
      backgroundColor: AppColors.surface,
      onRefresh: () async {
        ref.invalidate(daySummariesProvider);
        await ref.read(daySummariesProvider.future);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: pagePadding,
        children: [
          const Text(
            '趋势',
            style: TextStyle(
              fontSize: AppFontSizes.s28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
            ),
          ),
          const SizedBox(height: AppSpacing.s3),
          const Text(
            '近 14 天 · 缺口为正表示在减脂区间',
            style: TextStyle(
              fontSize: AppFontSizes.s12,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: AppSpacing.s16),
          GlassCard(
            radius: AppRadii.r26,
            padding: const EdgeInsets.all(AppSpacing.s18),
            child: Row(
              children: [
                Expanded(
                  child: StatColumn(
                    label: '平均摄入',
                    value: avgIntake == null ? '--' : '${avgIntake.round()}',
                    unit: 'kcal',
                  ),
                ),
                _divider(),
                Expanded(
                  child: StatColumn(
                    label: '平均消耗',
                    value: avgBurn == null ? '--' : '${avgBurn.round()}',
                    unit: 'kcal',
                  ),
                ),
                _divider(),
                Expanded(
                  child: StatColumn(
                    label: '平均缺口',
                    value: avgDeficit == null ? '--' : '${avgDeficit.round()}',
                    unit: 'kcal',
                    color: avgDeficit == null
                        ? null
                        : avgDeficit >= 0
                        ? AppColors.mint
                        : AppColors.orange,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.s14),
          GlassCard(
            radius: AppRadii.r26,
            padding: const EdgeInsets.all(AppSpacing.s18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '体重趋势',
                      style: TextStyle(
                        fontSize: AppFontSizes.s16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () =>
                          _addWeight(context, ref, profile, weights),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.mint,
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.s8,
                        ),
                      ),
                      child: const Text('记录体重'),
                    ),
                  ],
                ),
                if (weights.isEmpty)
                  EmptyState(
                    icon: Icons.monitor_weight_outlined,
                    title: '还没有体重记录',
                    message: '每周固定时间称一次，看趋势比看单次数字更有意义。',
                    action: FilledButton.tonalIcon(
                      onPressed: () =>
                          _addWeight(context, ref, profile, weights),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('记录第一次'),
                    ),
                  )
                else ...[
                  _WeightHeader(weights: weights, profile: profile),
                  const SizedBox(height: AppSpacing.s12),
                  SizedBox(
                    height: 200,
                    child: _WeightChart(
                      weights: weights,
                      goalWeight: profile?.goalWeightKg,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s6),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _LegendDot(color: AppColors.mint, label: '体重'),
                      SizedBox(width: AppSpacing.s16),
                      _LegendDot(color: AppColors.orange, label: '目标'),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.s14),
          GlassCard(
            radius: AppRadii.r26,
            padding: const EdgeInsets.all(AppSpacing.s18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '每日热量缺口',
                  style: TextStyle(
                    fontSize: AppFontSizes.s16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.s3),
                const Text(
                  '柱子向上是缺口，向下是盈余；灰色表示没有记录。',
                  style: TextStyle(
                    fontSize: AppFontSizes.s10_5,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(height: AppSpacing.s14),
                SizedBox(
                  height: 190,
                  child: summaries.isEmpty
                      ? const Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.mint,
                          ),
                        )
                      : _DeficitChart(summaries: summaries),
                ),
                const SizedBox(height: AppSpacing.s8),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _LegendDot(color: AppColors.mint, label: '缺口'),
                    SizedBox(width: AppSpacing.s14),
                    _LegendDot(color: AppColors.orange, label: '盈余'),
                    SizedBox(width: AppSpacing.s14),
                    _LegendDot(color: Colors.white24, label: '未记录'),
                  ],
                ),
              ],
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

  Future<void> _addWeight(
    BuildContext context,
    WidgetRef ref,
    Profile? profile,
    List<WeightLog> weights,
  ) async {
    final initial = weights.isNotEmpty
        ? weights.last.weightKg
        : (profile?.weightKg ?? 70);
    final value = await showDialog<double>(
      context: context,
      builder: (_) => _WeightDialog(initial: initial),
    );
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
      if (profile != null) {
        await db.updateProfileWeight(value);
      }
    } catch (e) {
      if (!context.mounted) return;
      showAppSnack(context, '记录失败：$e', error: true);
      return;
    }
    if (!context.mounted) return;
    showAppSnack(context, '体重已记录 · ${value.toStringAsFixed(1)} kg');
  }
}
