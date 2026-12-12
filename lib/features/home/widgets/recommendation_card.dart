import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../core/db/app_database.dart';
import '../../../core/models/models.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_tag.dart';
import '../../../core/widgets/common.dart';

/// "下一餐" suggestions as a horizontal carousel. The primary action logs the
/// whole recommendation in one tap; alternatives open a secondary sheet.
class RecommendationCard extends ConsumerWidget {
  const RecommendationCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final recs = ref.watch(recommendationsProvider);
    final now = ref.watch(nowProvider).value ?? DateTime.now();
    final meal = mealTypeForTime(now);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '下一餐 · ${mealTypeLabel(meal)}',
                style: t.text.section,
              ),
            ),
            TextButton.icon(
              onPressed: () =>
                  ref.read(recommendationSeedProvider.notifier).shuffle(),
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('换一换'),
            ),
          ],
        ),
        SizedBox(height: t.space.xs),
        if (recs.isLoading)
          AppCard(
            child: SizedBox(
              height: 168,
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: t.accentStrong,
                  ),
                ),
              ),
            ),
          )
        else if (recs.hasError)
          AppCard(
            child: Text(
              '推荐加载失败：${recs.error}',
              style: t.text.caption.copyWith(color: t.warningStrong),
            ),
          )
        else if ((recs.value ?? const []).isEmpty)
          AppCard(
            child: EmptyState(
              icon: Icons.restaurant_rounded,
              title: '先记一点，才好推荐',
              message: '添加今天的食物后，会按剩余热量和蛋白质给出下一餐。',
              action: FilledButton.tonalIcon(
                onPressed: () => context.push('/add-food?meal=$meal'),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('添加食物'),
              ),
            ),
          )
        else ...[
          SizedBox(
            height: 238,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: recs.value!.length,
              separatorBuilder: (_, _) => SizedBox(width: t.space.gap),
              itemBuilder: (context, index) {
                final recommendation = recs.value![index];
                return SizedBox(
                  width: 264,
                  child: _RecommendationTile(
                    recommendation: recommendation,
                    meal: meal,
                    onLog: () => _log(context, ref, recommendation, meal),
                  ),
                );
              },
            ),
          ),
          if (recs.value!.length > 1)
            Center(
              child: TextButton(
                onPressed: () =>
                    _showAlternatives(context, ref, recs.value!, meal),
                child: const Text('查看其他方案'),
              ),
            ),
        ],
      ],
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
          Text('其他方案', style: context.tokens.text.section),
          SizedBox(height: context.tokens.space.xxs),
          Text('选一组直接记入，或者回到首页继续换一换。', style: context.tokens.text.caption),
          SizedBox(height: context.tokens.space.lg),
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
              SizedBox(height: context.tokens.space.sm),
          ],
        ],
      ),
    );
  }
}

class _RecommendationTile extends StatelessWidget {
  const _RecommendationTile({
    required this.recommendation,
    required this.meal,
    required this.onLog,
  });

  final MealRecommendation recommendation;
  final String meal;
  final VoidCallback onLog;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final foods = recommendation.items
        .map((item) => item.food.name)
        .join(' + ');
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: AppTag(
                  label: recommendation.tag,
                  foreground: t.accentStrong,
                  background: t.accentSoft,
                ),
              ),
              SizedBox(width: t.space.sm),
              const Spacer(),
              Text(
                '${recommendation.calories.round()} kcal',
                style: t.text.numberSmall,
              ),
            ],
          ),
          SizedBox(height: t.space.md),
          Text(
            recommendation.reason,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
          ),
          SizedBox(height: t.space.sm),
          Text(
            foods,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.text.bodyStrong,
          ),
          SizedBox(height: t.space.xxs),
          Text(
            '蛋白 ${recommendation.proteinG.round()}g · '
            '脂肪 ${recommendation.fatG.round()}g · '
            '碳水 ${recommendation.carbsG.round()}g',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onLog,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              child: Text('记入${mealTypeLabel(meal)}'),
            ),
          ),
        ],
      ),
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
    final t = context.tokens;
    return AppCard(
      onTap: onTap,
      padding: EdgeInsets.all(t.space.md),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: t.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Text(
              '${index + 1}',
              style: t.text.numberSmall.copyWith(color: t.accentStrong),
            ),
          ),
          SizedBox(width: t.space.md),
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
                  style: t.text.bodyStrong,
                ),
                SizedBox(height: t.space.xxxs),
                Text(
                  '${recommendation.calories.round()} kcal · '
                  '蛋白 ${recommendation.proteinG.round()}g · '
                  '${recommendation.tag}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.caption,
                ),
              ],
            ),
          ),
          SizedBox(width: t.space.sm),
          Icon(Icons.add_circle_rounded, size: 22, color: t.accentStrong),
        ],
      ),
    );
  }
}
