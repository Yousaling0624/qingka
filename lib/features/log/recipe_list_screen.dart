import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/models/recipe.dart';
import '../../core/providers.dart';
import '../../core/services/recipe_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

/// 「我的食谱」: list, import, edit and log multi-ingredient recipes.
class RecipeListScreen extends ConsumerStatefulWidget {
  const RecipeListScreen({super.key, this.mealType, this.day});

  /// When opened from a specific meal/day, logging uses them instead of now.
  final String? mealType;
  final DateTime? day;

  @override
  ConsumerState<RecipeListScreen> createState() => _RecipeListScreenState();
}

class _RecipeListScreenState extends ConsumerState<RecipeListScreen> {
  bool _importing = false;

  Future<void> _import() async {
    if (_importing) return;
    PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        dialogTitle: '选择食谱 JSON 文件',
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '无法打开文件选择器：$e', error: true);
      return;
    }
    if (file == null || !mounted) return;

    String content;
    try {
      content = utf8.decode(await file.readAsBytes());
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '读取文件失败：$e', error: true);
      return;
    }
    if (!mounted) return;
    if (content.trim().isEmpty) {
      showAppSnack(context, '没有读到文件内容', error: true);
      return;
    }

    setState(() => _importing = true);
    try {
      final result = await ref.read(recipeServiceProvider).importJson(content);
      ref.invalidate(recipesProvider);
      if (!mounted) return;
      setState(() => _importing = false);
      if (result.hasSkipped) {
        await _showSkipped(result);
      } else {
        showAppSnack(context, '已导入 ${result.imported.length} 个食谱');
      }
    } on RecipeImportException catch (e) {
      if (!mounted) return;
      setState(() => _importing = false);
      showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _importing = false);
      showAppSnack(context, '导入失败：$e', error: true);
    }
  }

  Future<void> _showSkipped(RecipeImportResult result) async {
    final imported = result.imported.length;
    final skipped = result.skipped;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final t = dialogContext.tokens;
        return AlertDialog(
          title: Text(
            imported == 0
                ? '没有导入任何食谱'
                : '已导入 $imported 个，跳过 ${skipped.length} 个',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final reason in skipped) ...[
                  Text('• $reason', style: t.text.body),
                  SizedBox(height: t.space.xs),
                ],
                SizedBox(height: t.space.sm),
                Text(
                  '食材可以在文件里附上 caloriesPer100g 等每 100g 营养字段，或先在食物库中创建同名食物后重新导入。',
                  style: t.text.caption.copyWith(height: 1.5),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('知道了'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showFormatHelp() {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final t = dialogContext.tokens;
        return AlertDialog(
          title: const Text('食谱 JSON 格式'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '支持数组或 {"recipes": [...]}。食材只需名称和克数，会在本地食物库里按名称匹配；找不到时可在食材上填写每 100g 营养字段。',
                  style: t.text.body.copyWith(height: 1.5),
                ),
                SizedBox(height: t.space.md),
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(t.space.md),
                  decoration: BoxDecoration(
                    color: t.cardMuted,
                    borderRadius: BorderRadius.circular(t.radii.button),
                  ),
                  child: Text(
                    '[\n'
                    '  {\n'
                    '    "name": "番茄炒蛋",\n'
                    '    "servings": 2,\n'
                    '    "ingredients": [\n'
                    '      {"name": "番茄", "grams": 300},\n'
                    '      {"name": "鸡蛋", "grams": 100}\n'
                    '    ]\n'
                    '  }\n'
                    ']',
                    style: t.text.caption.copyWith(height: 1.5),
                  ),
                ),
                SizedBox(height: t.space.md),
                Text(
                  '可选字段：description；食材的 caloriesPer100g、proteinPer100g、fatPer100g、carbsPer100g、sodiumPer100g。',
                  style: t.text.caption.copyWith(height: 1.5),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('知道了'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _log(Recipe recipe) async {
    final db = ref.read(databaseProvider);
    final messenger = ScaffoldMessenger.of(context);
    final now = DateTime.now();
    final day = widget.day ?? now;
    final mealType = widget.mealType ?? mealTypeForTime(now);
    final eatenAt = isSameDay(day, now)
        ? now
        : DateTime(day.year, day.month, day.day, 12);
    try {
      final ingredients = await db.getRecipeIngredients(recipe.id);
      final entryId = await ref
          .read(recipeServiceProvider)
          .logServing(
            recipe: recipe,
            ingredients: ingredients,
            mealType: mealType,
            eatenAt: eatenAt,
          );
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '已记入${mealTypeLabel(mealType)} · ${recipe.name} · '
            '${formatNutrient(recipe.caloriesPerServing)} kcal',
          ),
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => db.deleteMealEntry(entryId),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '记入失败：$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final recipesAsync = ref.watch(recipesProvider);
    final mealType = widget.mealType ?? mealTypeForTime(DateTime.now());
    return AppDetailScaffold(
      title: '我的食谱',
      subtitle: '多食材 · 每份营养自动计算',
      onBack: () => context.pop(),
      actions: [
        AppIconButton(
          icon: Icons.file_open_rounded,
          tooltip: '导入食谱 JSON',
          onTap: _importing ? null : _import,
        ),
        AppIconButton(
          icon: Icons.help_outline_rounded,
          tooltip: '食谱 JSON 格式',
          onTap: _showFormatHelp,
        ),
      ],
      bottomBar: PillButton(
        label: '新建食谱',
        icon: Icons.add_rounded,
        style: PillButtonStyle.primary,
        expand: true,
        onPressed: () => context.push('/recipes/new'),
      ),
      children: [
        ...recipesAsync.when(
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
          data: (recipes) {
            if (recipes.isEmpty) {
              return [
                const BentoCard(
                  child: EmptyHint(
                    icon: Icons.menu_book_rounded,
                    title: '还没有食谱',
                    message:
                        '把常做的菜按「多食材 + 份数」存下来，每份热量和三大营养素会自动计算。'
                        '也可以导入 JSON 食谱文件。',
                  ),
                ),
                SizedBox(height: t.space.gap),
                PillButton(
                  label: '从 JSON 导入食谱',
                  icon: Icons.file_open_rounded,
                  style: PillButtonStyle.secondary,
                  expand: true,
                  loading: _importing,
                  onPressed: _importing ? null : _import,
                ),
              ];
            }
            return [
              AppSectionTitle(title: '共 ${recipes.length} 个'),
              SettingsGroup(
                children: [
                  for (final recipe in recipes)
                    SettingsTile(
                      icon: recipe.source == 'imported'
                          ? Icons.file_download_done_rounded
                          : Icons.menu_book_rounded,
                      iconColor: recipe.source == 'imported'
                          ? t.featureBackup
                          : t.accentStrong,
                      title: recipe.name,
                      subtitle:
                          '每份 ${formatNutrient(recipe.caloriesPerServing)} kcal · '
                          '蛋白 ${formatNutrient(recipe.proteinPerServing)}g · '
                          '脂肪 ${formatNutrient(recipe.fatPerServing)}g · '
                          '碳水 ${formatNutrient(recipe.carbsPerServing)}g · '
                          '${recipe.servings} 份',
                      onTap: () => context.push('/recipes/edit', extra: recipe),
                      trailing: IconButton(
                        tooltip: '记入${mealTypeLabel(mealType)} 1 份',
                        onPressed: () => _log(recipe),
                        icon: Icon(
                          Icons.add_circle_outline_rounded,
                          size: 22,
                          color: t.accentStrong,
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: t.space.md),
              Text('点右侧 + 记入 1 份；点食谱可编辑食材或删除。', style: t.text.caption),
            ];
          },
        ),
      ],
    );
  }
}
