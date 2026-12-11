import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../core/db/app_database.dart';
import '../../../core/models/models.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/glass.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';

class RecommendationCard extends ConsumerWidget {
  const RecommendationCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recs = ref.watch(recommendationsProvider);
    final now = ref.watch(nowProvider).value ?? DateTime.now();
    final meal = mealTypeForTime(now);

    return GlassCard(
      radius: AppRadii.r28,
      padding: const EdgeInsets.all(AppSpacing.s18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '下一餐 · ${mealTypeLabel(meal)}',
                  style: const TextStyle(
                    fontSize: AppFontSizes.s16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () =>
                    ref.read(recommendationSeedProvider.notifier).shuffle(),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.mint,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.s8,
                  ),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('换一换'),
              ),
            ],
          ),
          if (recs.isLoading) ...[
            const SizedBox(height: AppSpacing.s24),
            const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.mint,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.s24),
          ] else if (recs.hasError) ...[
            const SizedBox(height: AppSpacing.s8),
            Text(
              '推荐加载失败：${recs.error}',
              style: const TextStyle(
                fontSize: AppFontSizes.s12,
                color: AppColors.orange,
              ),
            ),
          ] else if ((recs.value ?? const []).isEmpty) ...[
            EmptyState(
              icon: Icons.restaurant_rounded,
              title: '先记一点，才好推荐',
              message: '添加今天的食物后，会按剩余热量和蛋白质给出下一餐。',
              action: FilledButton.tonalIcon(
                onPressed: () => context.push('/add-food?meal=$meal'),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('添加食物'),
              ),
            ),
          ] else ...[
            _MainRecommendation(
              recommendation: recs.value!.first,
              meal: meal,
              onLog: () => _log(context, ref, recs.value!.first, meal),
              onAlternatives: () =>
                  _showAlternatives(context, ref, recs.value!, meal),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _log(
    BuildContext context,
    WidgetRef ref,
    MealRecommendation recommendation,
    String meal,
  ) async {
    final db = ref.read(databaseProvider);
    const uuid = Uuid();
    final now = DateTime.now();
    try {
      for (final item in recommendation.items) {
        await db.addMealEntry(
          MealEntriesCompanion.insert(
            id: uuid.v4(),
            eatenAt: now,
            mealType: meal,
            foodId: Value(item.food.id),
            name: item.food.name,
            grams: item.grams,
            calories: item.calories,
            proteinG: item.proteinG,
            fatG: item.fatG,
            carbsG: item.carbsG,
            sodiumMg: item.sodiumMg,
          ),
        );
      }
      if (!context.mounted) return;
      showAppSnack(
        context,
        '已记入${mealTypeLabel(meal)} · ${recommendation.calories.round()} kcal',
      );
    } catch (e) {
      if (!context.mounted) return;
      showAppSnack(context, '记入失败：$e', error: true);
    }
  }

  void _showAlternatives(
    BuildContext context,
    WidgetRef ref,
    List<MealRecommendation> recommendations,
    String meal,
  ) {
    showGlassSheet<void>(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '其他方案',
            style: TextStyle(
              fontSize: AppFontSizes.s20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: AppSpacing.s4),
          const Text(
            '选一组直接记入，或者继续换一换。',
            style: TextStyle(
              fontSize: AppFontSizes.s12,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: AppSpacing.s16),
          for (var i = 0; i < recommendations.length; i++) ...[
            _AlternativeTile(
              recommendation: recommendations[i],
              index: i,
              onTap: () async {
                Navigator.of(context).pop();
                await _log(context, ref, recommendations[i], meal);
              },
            ),
            if (i != recommendations.length - 1)
              const SizedBox(height: AppSpacing.s10),
          ],
          const SizedBox(height: AppSpacing.s8),
        ],
      ),
    );
  }
}

class _MainRecommendation extends StatelessWidget {
  const _MainRecommendation({
    required this.recommendation,
    required this.meal,
    required this.onLog,
    required this.onAlternatives,
  });

  final MealRecommendation recommendation;
  final String meal;
  final VoidCallback onLog;
  final VoidCallback onAlternatives;

  @override
  Widget build(BuildContext context) {
    final tagColor = recommendation.tag == '即食'
        ? AppColors.mint
        : AppColors.orange;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpacing.s2),
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.s8,
                vertical: AppSpacing.s3,
              ),
              decoration: BoxDecoration(
                color: tagColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadii.r99),
                border: Border.all(color: tagColor.withValues(alpha: 0.25)),
              ),
              child: Text(
                recommendation.tag,
                style: TextStyle(
                  fontSize: AppFontSizes.s10,
                  fontWeight: FontWeight.w700,
                  color: tagColor,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.s8),
            Expanded(
              child: Text(
                recommendation.reason,
                style: const TextStyle(
                  fontSize: AppFontSizes.s11_5,
                  color: AppColors.muted,
                  height: 1.4,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.s12),
        for (final item in recommendation.items)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.s8),
            child: Row(
              children: [
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tagColor.withValues(alpha: 0.8),
                  ),
                ),
                const SizedBox(width: AppSpacing.s9),
                Expanded(
                  child: Text(
                    item.food.name,
                    style: const TextStyle(
                      fontSize: AppFontSizes.s14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  formatGrams(item.grams),
                  style: const TextStyle(
                    fontSize: AppFontSizes.s11,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(width: AppSpacing.s10),
                SizedBox(
                  width: 58,
                  child: Text(
                    '${item.calories.round()} kcal',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: AppFontSizes.s11_5,
                      color: AppColors.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: AppSpacing.s2),
        Text(
          '合计 ${recommendation.calories.round()} kcal · 蛋白 ${recommendation.proteinG.round()}g · 脂肪 ${recommendation.fatG.round()}g · 碳水 ${recommendation.carbsG.round()}g',
          style: const TextStyle(
            fontSize: AppFontSizes.s11,
            color: AppColors.muted,
            height: 1.45,
          ),
        ),
        const SizedBox(height: AppSpacing.s14),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: onLog,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  backgroundColor: AppColors.mint,
                  foregroundColor: AppColors.onMint,
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text('记入${mealTypeLabel(meal)}'),
              ),
            ),
            const SizedBox(width: AppSpacing.s10),
            OutlinedButton(
              onPressed: onAlternatives,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.s14),
              ),
              child: const Text('其他方案'),
            ),
          ],
        ),
      ],
    );
  }
}

class _AlternativeTile extends StatelessWidget {
  const _AlternativeTile({
    required this.recommendation,
    required this.index,
    required this.onTap,
  });

  final MealRecommendation recommendation;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.s14),
        decoration: BoxDecoration(
          color: (isDark ? Colors.white : Colors.black).withValues(
            alpha: isDark ? 0.045 : 0.035,
          ),
          borderRadius: BorderRadius.circular(AppRadii.r20),
          border: Border.all(
            color: (isDark ? Colors.white : Colors.black).withValues(
              alpha: isDark ? 0.10 : 0.08,
            ),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.mint.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadii.r10),
              ),
              child: Text(
                '${index + 1}',
                style: const TextStyle(
                  fontSize: AppFontSizes.s12,
                  fontWeight: FontWeight.w800,
                  color: AppColors.mint,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    recommendation.items
                        .map((item) => item.food.name)
                        .join(' + '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: AppFontSizes.s13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s3),
                  Text(
                    '${recommendation.calories.round()} kcal · 蛋白 ${recommendation.proteinG.round()}g · ${recommendation.tag}',
                    style: const TextStyle(
                      fontSize: AppFontSizes.s10_5,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.s8),
            const Icon(
              Icons.add_circle_outline_rounded,
              size: 21,
              color: AppColors.mint,
            ),
          ],
        ),
      ),
    );
  }
}
