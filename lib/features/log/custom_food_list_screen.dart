import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/repositories/food_repository.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/food_source.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

/// 「我的食物」: list, edit and delete custom / AI-recognized foods.
class CustomFoodListScreen extends ConsumerWidget {
  const CustomFoodListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final foodsAsync = ref.watch(manageableFoodsProvider);
    return AppDetailScaffold(
      title: '我的食物',
      subtitle: '自定义食物与 AI 识别菜品',
      onBack: () => context.pop(),
      bottomBar: PillButton(
        label: '新建自定义食物',
        icon: Icons.add_rounded,
        style: PillButtonStyle.primary,
        expand: true,
        onPressed: () => context.push('/food/new'),
      ),
      children: [
        ...foodsAsync.when(
          loading: () => [
            Padding(
              padding: EdgeInsets.symmetric(vertical: t.space.xxl),
              child: Center(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: t.accentStrong,
                ),
              ),
            ),
          ],
          error: (error, _) => [
            InlineNotice(
              message: '加载失败：$error',
              icon: Icons.error_outline_rounded,
              color: t.warningStrong,
            ),
          ],
          data: (foods) {
            if (foods.isEmpty) {
              return [
                const BentoCard(
                  child: EmptyHint(
                    icon: Icons.restaurant_menu_rounded,
                    title: '还没有自定义食物',
                    message: '创建常吃的家常菜或 AI 识别过的菜品，之后可以在这里修改营养、份量和单位。',
                  ),
                ),
              ];
            }
            return [
              AppSectionTitle(title: '共 ${foods.length} 个'),
              SettingsGroup(
                children: [
                  for (final food in foods)
                    SettingsTile(
                      icon: food.source == 'ai'
                          ? Icons.auto_awesome_rounded
                          : Icons.restaurant_rounded,
                      iconColor: food.source == 'ai'
                          ? t.featureAi
                          : t.accentStrong,
                      title: food.name,
                      subtitle:
                          '${food.category} · '
                          '${formatNutrient(food.caloriesPer100g)} kcal/100g · '
                          '默认 ${food.portionLabel} · '
                          '${foodSourceInfo(food.source).shortLabel}',
                      onTap: () => context.push('/food/new', extra: food),
                      trailing: IconButton(
                        tooltip: '删除 ${food.name}',
                        onPressed: () => _delete(context, ref, food),
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                          color: t.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: t.space.md),
              Text('点一条食物可以修改；删除后历史记录仍保留当时的份量与营养。', style: t.text.caption),
            ];
          },
        ),
      ],
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, Food food) async {
    final ok = await confirmAction(
      context,
      title: '删除「${food.name}」？',
      message: '删除后不再出现在搜索和「我的食物」中；已记录的历史仍保留当时的份量与营养。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    final repository = ref.read(foodRepositoryProvider);
    try {
      await repository.deleteFood(food.id);
      ref.invalidate(foodsProvider);
      ref.invalidate(foodHistoryProvider);
      ref.invalidate(manageableFoodsProvider);
      if (!context.mounted) return;
      showAppSnack(
        context,
        '已删除 ${food.name}',
        action: SnackBarAction(
          label: '撤销',
          onPressed: () async {
            await repository.restoreFood(food);
            ref.invalidate(foodsProvider);
            ref.invalidate(foodHistoryProvider);
            ref.invalidate(manageableFoodsProvider);
          },
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      showAppSnack(context, '删除失败：$e', error: true);
    }
  }
}
