import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../core/db/app_database.dart';
import '../../../core/models/models.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_tag.dart';
import '../../../core/widgets/bento.dart';
import '../../../core/widgets/common.dart';

/// Card height tuned for two food rows. Every extra ingredient extends the
/// card, so a recommendation never hides part of its list behind a count hint.
const double _baseTileHeight = 344;
const int _compactItemCount = 2;

double _tileHeightFor(BuildContext context, int maxItems) {
  final t = context.tokens;
  final scaler = MediaQuery.textScalerOf(context);
  double lineHeight(TextStyle style) =>
      scaler.scale(style.fontSize ?? 0) * (style.height ?? 1);
  final rowExtent =
      t.space.sm * 2 +
      t.space.xxxs +
      lineHeight(t.text.bodyStrong) +
      lineHeight(t.text.caption) +
      t.space.hairline;
  final extraRows = maxItems > _compactItemCount
      ? maxItems - _compactItemCount
      : 0;
  return _baseTileHeight + extraRows * rowExtent;
}

/// "下一餐" suggestions as a paged carousel. Each page is a bento card with
/// flat food rows, totals and a primary log action; the header's 换一换 pill
/// reshuffles the underlying recommendation seed.
class RecommendationCard extends ConsumerStatefulWidget {
  const RecommendationCard({super.key});

  @override
  ConsumerState<RecommendationCard> createState() => _RecommendationCardState();
}

class _RecommendationCardState extends ConsumerState<RecommendationCard>
    with TickerProviderStateMixin {
  final PageController _controller = PageController(viewportFraction: 0.94);
  late final AnimationController _spinController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );
  late final AnimationController _refreshController = AnimationController(
    vsync: this,
    duration: AppMotion.staggerItem,
    value: 1,
  );
  late final Animation<double> _refreshOpacity = CurvedAnimation(
    parent: _refreshController,
    curve: AppMotion.easeOutCubic,
  );
  late final Animation<Offset> _refreshOffset =
      Tween<Offset>(begin: const Offset(0, 0.04), end: Offset.zero).animate(
        CurvedAnimation(
          parent: _refreshController,
          curve: AppMotion.easeOutCubic,
        ),
      );
  int _page = 0;
  bool _fallbackNoticeShown = false;
  bool _refreshRequested = false;

  @override
  void dispose() {
    _spinController.dispose();
    _refreshController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _startSpinning() {
    if (!_spinController.isAnimating) _spinController.repeat();
  }

  void _stopSpinning() {
    if (_spinController.isAnimating || _spinController.value != 0) {
      _spinController
        ..stop()
        ..value = 0;
    }
  }

  void _playRefresh() {
    if (AppMotion.reduce(context)) {
      _refreshController.value = 1;
      return;
    }
    _refreshController.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final recsAsync = ref.watch(recommendationsProvider);
    ref.listen<AsyncValue<RecommendationResult>>(recommendationsProvider, (
      previous,
      next,
    ) {
      if (next.isLoading) {
        _startSpinning();
        return;
      }
      _stopSpinning();
      final wasRefreshing = _refreshRequested || (previous?.isLoading ?? false);
      _refreshRequested = false;
      if (wasRefreshing) _playRefresh();
    });
    final now = ref.watch(nowProvider).value ?? DateTime.now();
    final meal = mealTypeForTime(now);
    final result = recsAsync.value ?? RecommendationResult.empty;
    final recs = result.recommendations;
    final loading = recsAsync.isLoading;
    final maxItems = recs.fold<int>(
      0,
      (count, rec) => rec.items.length > count ? rec.items.length : count,
    );
    final tileHeight = _tileHeightFor(context, maxItems);

    if (result.aiError != null && !_fallbackNoticeShown) {
      _fallbackNoticeShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showAppSnack(context, 'AI 推荐暂时不可用，已切换为本地推荐');
      });
    }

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
            PillButton(
              label: '换一换',
              icon: Icons.refresh_rounded,
              iconRotation: _spinController,
              height: 32,
              onPressed: loading
                  ? null
                  : () {
                      _refreshRequested = true;
                      _startSpinning();
                      ref.read(recommendationSeedProvider.notifier).shuffle();
                      if (_controller.hasClients) {
                        _controller.animateToPage(
                          0,
                          duration: AppMotion.duration(context, AppMotion.nav),
                          curve: AppMotion.easeOutCubic,
                        );
                      }
                      setState(() => _page = 0);
                    },
            ),
          ],
        ),
        SizedBox(height: t.space.sm),
        if (loading && !recsAsync.hasValue)
          BentoCard(
            height: 200,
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
          )
        else if (recsAsync.hasError && !recsAsync.hasValue)
          BentoCard(
            child: Text(
              '推荐加载失败：${recsAsync.error}',
              style: t.text.caption.copyWith(color: t.warningStrong),
            ),
          )
        else if (recs.isEmpty)
          BentoCard(
            child: EmptyHint(
              icon: Icons.restaurant_rounded,
              title: '先记一点，才好推荐',
              message: '添加今天的食物后，会按剩余热量和蛋白质给出下一餐。',
              action: PillButton(
                label: '添加食物',
                style: PillButtonStyle.primary,
                onPressed: () => context.push('/add-food?meal=$meal'),
              ),
            ),
          )
        else ...[
          FadeTransition(
            opacity: _refreshOpacity,
            child: SlideTransition(
              position: _refreshOffset,
              child: SizedBox(
                height: tileHeight,
                child: PageView.builder(
                  controller: _controller,
                  padEnds: false,
                  itemCount: recs.length,
                  onPageChanged: (index) => setState(() => _page = index),
                  itemBuilder: (context, index) => Padding(
                    padding: EdgeInsets.only(right: t.space.gap),
                    child: _RecommendationTile(
                      recommendation: recs[index],
                      meal: meal,
                      height: tileHeight,
                      onLog: () => _log(recs[index], meal),
                      onAlternatives: recs.length > 1
                          ? () => _showAlternatives(recs, meal)
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(height: t.space.md),
          Semantics(
            label:
                '第 ${_page.clamp(0, recs.length - 1) + 1} 页，共 ${recs.length} 页',
            child: Row(
              children: [
                for (var i = 0; i < recs.length; i++)
                  AnimatedContainer(
                    duration: AppMotion.nav,
                    curve: Curves.easeOut,
                    width: i == _page ? 16 : 6,
                    height: 6,
                    margin: EdgeInsets.only(right: t.space.xs),
                    decoration: BoxDecoration(
                      color: i == _page ? t.accentStrong : t.track,
                      borderRadius: BorderRadius.circular(t.radii.pill),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _log(MealRecommendation recommendation, String meal) async {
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
      if (!mounted) return;
      AppMotion.successHaptic();
      showAppSnack(
        context,
        '已记入${mealTypeLabel(meal)} · ${formatNutrient(recommendation.calories)} kcal',
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '记入失败：$e', error: true);
    }
  }

  void _showAlternatives(
    List<MealRecommendation> recommendations,
    String meal,
  ) {
    final t = context.tokens;
    showAppSheet<void>(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('其他方案', style: t.text.section),
          SizedBox(height: t.space.xxs),
          Text('选一组直接记入，或者回到首页继续换一换。', style: t.text.caption),
          SizedBox(height: t.space.lg),
          for (final recommendation in recommendations)
            Padding(
              padding: EdgeInsets.only(bottom: t.space.sm),
              child: NestedTile(
                title: recommendation.items
                    .map((item) => item.food.name)
                    .join(' + '),
                subtitle:
                    '${formatNutrient(recommendation.calories)} kcal · '
                    '蛋白 ${formatNutrient(recommendation.proteinG)}g · '
                    '${recommendation.tag}',
                trailing: Icon(
                  Icons.add_circle_rounded,
                  size: 22,
                  color: t.accentStrong,
                ),
                onTap: () async {
                  Navigator.of(context).pop();
                  await _log(recommendation, meal);
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _RecommendationTile extends StatelessWidget {
  const _RecommendationTile({
    required this.recommendation,
    required this.meal,
    required this.height,
    required this.onLog,
    required this.onAlternatives,
  });

  final MealRecommendation recommendation;
  final String meal;
  final double height;
  final VoidCallback onLog;
  final VoidCallback? onAlternatives;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final items = recommendation.items;

    return BentoCard(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      flex: 1,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: AppTag(
                          label: recommendation.tag,
                          foreground: t.accentStrong,
                          background: t.accentSoft,
                        ),
                      ),
                    ),
                    SizedBox(width: t.space.xxs),
                    Flexible(
                      flex: 2,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: AppTag(
                          label: recommendation.fromAi ? 'AI 推荐' : '本地推荐',
                          foreground: recommendation.fromAi
                              ? t.featureAi
                              : t.textSecondary,
                          background: recommendation.fromAi
                              ? t.tintOf(t.featureAi, 0.12)
                              : t.cardMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.xs),
              Text(
                '${formatNutrient(recommendation.calories)} kcal',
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
          SizedBox(height: t.space.md),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Container(height: t.space.hairline, color: t.divider),
            _RecommendationFoodRow(item: items[i]),
          ],
          const Spacer(),
          Text(
            '蛋白 ${formatNutrient(recommendation.proteinG)}g · '
            '脂肪 ${formatNutrient(recommendation.fatG)}g · '
            '碳水 ${formatNutrient(recommendation.carbsG)}g',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
          ),
          SizedBox(height: t.space.md),
          Row(
            children: [
              Expanded(
                child: PillButton(
                  label: '记入${mealTypeLabel(meal)}',
                  style: PillButtonStyle.primary,
                  height: AppMetrics.secondaryButtonHeight,
                  onPressed: onLog,
                ),
              ),
              if (onAlternatives != null) ...[
                SizedBox(width: t.space.sm),
                PillButton(
                  label: '其他',
                  height: AppMetrics.secondaryButtonHeight,
                  onPressed: onAlternatives,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _RecommendationFoodRow extends StatelessWidget {
  const _RecommendationFoodRow({required this.item});

  final RecommendedItem item;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: t.space.sm),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.food.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.bodyStrong,
                ),
                SizedBox(height: t.space.xxxs),
                Text(
                  formatGrams(item.grams),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.caption,
                ),
              ],
            ),
          ),
          SizedBox(width: t.space.sm),
          Text(
            '${formatNutrient(item.calories)} kcal',
            style: t.text.numberSmall.copyWith(color: t.textSecondary),
          ),
        ],
      ),
    );
  }
}
