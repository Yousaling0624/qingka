import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/models/recipe.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/number_format.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/number_input_formatter.dart';

class _IngredientDraft {
  _IngredientDraft({
    this.foodId,
    required this.name,
    required this.grams,
    required this.calories,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.sodiumMg,
  });

  final String? foodId;
  final String name;
  double grams;
  double calories;
  double proteinG;
  double fatG;
  double carbsG;
  double sodiumMg;

  RecipeIngredientInput toInput() => RecipeIngredientInput(
    foodId: foodId,
    name: name,
    grams: grams,
    calories: calories,
    proteinG: proteinG,
    fatG: fatG,
    carbsG: carbsG,
    sodiumMg: sodiumMg,
  );
}

class RecipeEditorScreen extends ConsumerStatefulWidget {
  const RecipeEditorScreen({super.key, this.existing});

  final Recipe? existing;

  @override
  ConsumerState<RecipeEditorScreen> createState() => _RecipeEditorScreenState();
}

class _RecipeEditorScreenState extends ConsumerState<RecipeEditorScreen> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _servings = TextEditingController(text: '1');
  final List<_IngredientDraft> _ingredients = [];
  bool _loading = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing == null) return;
    _name.text = existing.name;
    _description.text = existing.description;
    _servings.text = existing.servings.toString();
    _loading = true;
    _loadIngredients(existing.id);
  }

  Future<void> _loadIngredients(String recipeId) async {
    try {
      final rows = await ref
          .read(databaseProvider)
          .getRecipeIngredients(recipeId);
      if (!mounted) return;
      setState(() {
        _ingredients
          ..clear()
          ..addAll([
            for (final row in rows)
              _IngredientDraft(
                foodId: row.foodId,
                name: row.name,
                grams: row.grams,
                calories: row.calories,
                proteinG: row.proteinG,
                fatG: row.fatG,
                carbsG: row.carbsG,
                sodiumMg: row.sodiumMg,
              ),
          ]);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showAppSnack(context, '读取食材失败：$e', error: true);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _servings.dispose();
    super.dispose();
  }

  int get _servingCount => int.tryParse(_servings.text.trim()) ?? 1;

  RecipeNutrition get _perServing {
    final total = RecipeNutrition(
      calories: _ingredients.fold(0.0, (sum, item) => sum + item.calories),
      proteinG: _ingredients.fold(0.0, (sum, item) => sum + item.proteinG),
      fatG: _ingredients.fold(0.0, (sum, item) => sum + item.fatG),
      carbsG: _ingredients.fold(0.0, (sum, item) => sum + item.carbsG),
      sodiumMg: _ingredients.fold(0.0, (sum, item) => sum + item.sodiumMg),
    );
    final divisor = _servingCount <= 0 ? 1 : _servingCount;
    return RecipeNutrition(
      calories: total.calories / divisor,
      proteinG: total.proteinG / divisor,
      fatG: total.fatG / divisor,
      carbsG: total.carbsG / divisor,
      sodiumMg: total.sodiumMg / divisor,
    );
  }

  Future<void> _addIngredient() async {
    List<Food> foods;
    try {
      foods = await ref.read(foodsProvider.future);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '读取食物库失败：$e', error: true);
      return;
    }
    if (!mounted) return;
    final food = await showAppSheet<Food>(
      context,
      _IngredientPicker(foods: foods),
    );
    if (food == null || !mounted) return;
    final grams = await _askGrams(
      title: '「${food.name}」用多少克？',
      initial: food.defaultPortionGrams,
    );
    if (grams == null || !mounted) return;
    final ratio = grams / 100;
    setState(() {
      _ingredients.add(
        _IngredientDraft(
          foodId: food.id,
          name: food.name,
          grams: grams,
          calories: food.caloriesPer100g * ratio,
          proteinG: food.proteinPer100g * ratio,
          fatG: food.fatPer100g * ratio,
          carbsG: food.carbsPer100g * ratio,
          sodiumMg: food.sodiumPer100g * ratio,
        ),
      );
    });
  }

  Future<void> _editGrams(int index) async {
    final item = _ingredients[index];
    final grams = await _askGrams(
      title: '修改「${item.name}」克数',
      initial: item.grams,
    );
    if (grams == null || !mounted) return;
    final ratio = item.grams <= 0 ? 0.0 : grams / item.grams;
    setState(() {
      item.grams = grams;
      item.calories *= ratio;
      item.proteinG *= ratio;
      item.fatG *= ratio;
      item.carbsG *= ratio;
      item.sodiumMg *= ratio;
    });
  }

  Future<double?> _askGrams({required String title, required double initial}) {
    return showDialog<double>(
      context: context,
      builder: (_) => _GramsDialog(title: title, initial: initial),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final servings = int.tryParse(_servings.text.trim());
    if (name.isEmpty) {
      showAppSnack(context, '给食谱起个名字', error: true);
      return;
    }
    if (servings == null || servings < 1 || servings > 50) {
      showAppSnack(context, '份数请在 1–50 之间', error: true);
      return;
    }
    if (_ingredients.isEmpty) {
      showAppSnack(context, '至少添加一个食材', error: true);
      return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final existing = widget.existing;
    try {
      await ref
          .read(recipeServiceProvider)
          .saveDraft(
            RecipeDraft(
              name: name,
              description: _description.text.trim(),
              servings: servings,
              ingredients: [for (final item in _ingredients) item.toInput()],
            ),
            existingId: existing?.id,
          );
      ref.invalidate(recipesProvider);
      if (existing != null) {
        ref.invalidate(recipeIngredientsProvider(existing.id));
      }
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(existing == null ? '已保存食谱：$name' : '已更新食谱：$name'),
        ),
      );
    } on RecipeImportException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '保存失败：$e', error: true);
    }
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    if (existing == null) return;
    final ok = await confirmAction(
      context,
      title: '删除食谱「${existing.name}」？',
      message: '删除后不再出现在食谱列表；已记入的饮食记录不受影响。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(recipeServiceProvider).deleteRecipe(existing.id);
      ref.invalidate(recipesProvider);
      ref.invalidate(recipeIngredientsProvider(existing.id));
      if (!mounted) return;
      Navigator.of(context).pop();
      showAppSnack(context, '已删除 ${existing.name}');
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '删除失败：$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final editing = widget.existing != null;
    final perServing = _perServing;
    final totalGrams = _ingredients.fold(0.0, (sum, item) => sum + item.grams);
    final totalKcal = _ingredients.fold(
      0.0,
      (sum, item) => sum + item.calories,
    );
    return AppDetailScaffold(
      title: editing ? '编辑食谱' : '新建食谱',
      subtitle: '多食材 · 每份营养自动计算',
      onBack: () => context.pop(),
      actions: [
        if (editing)
          AppIconButton(
            icon: Icons.delete_outline_rounded,
            tooltip: '删除食谱',
            onTap: _delete,
          ),
      ],
      bottomBar: PillButton(
        label: '保存食谱',
        style: PillButtonStyle.primary,
        icon: Icons.check_rounded,
        expand: true,
        loading: _saving,
        onPressed: _saving || _loading ? null : _save,
      ),
      children: [
        if (_loading)
          Padding(
            padding: EdgeInsets.symmetric(vertical: t.space.xxl),
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: t.accentStrong,
              ),
            ),
          )
        else ...[
          const AppSectionTitle(title: '基本信息'),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _labeledField(
                  label: '名称',
                  child: TextField(
                    controller: _name,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(hintText: '例如：番茄炒蛋'),
                  ),
                ),
                SizedBox(height: t.space.md),
                _labeledField(
                  label: '份数（这个食谱够几个人吃）',
                  child: TextField(
                    controller: _servings,
                    keyboardType: TextInputType.number,
                    inputFormatters: const [
                      DecimalTextInputFormatter(
                        maxIntegerDigits: 2,
                        maxDecimalDigits: 0,
                      ),
                    ],
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(suffixText: '份'),
                  ),
                ),
                SizedBox(height: t.space.md),
                _labeledField(
                  label: '说明（可选）',
                  child: TextField(
                    controller: _description,
                    maxLines: 2,
                    decoration: const InputDecoration(hintText: '做法或备注'),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: t.space.gap),
          AppSectionTitle(title: '食材（${_ingredients.length}）'),
          if (_ingredients.isEmpty)
            const BentoCard(
              child: EmptyHint(
                icon: Icons.blender_outlined,
                title: '还没有食材',
                message: '从食物库添加食材和克数，每份营养会自动按份数折算。',
              ),
            )
          else
            SettingsGroup(
              children: [
                for (var i = 0; i < _ingredients.length; i++)
                  SettingsTile(
                    icon: Icons.restaurant_rounded,
                    iconColor: t.accentStrong,
                    title: _ingredients[i].name,
                    subtitle:
                        '${formatNutrient(_ingredients[i].grams)} g · '
                        '${formatNutrient(_ingredients[i].calories)} kcal',
                    onTap: () => _editGrams(i),
                    trailing: IconButton(
                      tooltip: '移除 ${_ingredients[i].name}',
                      onPressed: () => setState(() => _ingredients.removeAt(i)),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: t.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          SizedBox(height: t.space.md),
          PillButton(
            label: '添加食材',
            icon: Icons.add_rounded,
            style: PillButtonStyle.secondary,
            expand: true,
            onPressed: _addIngredient,
          ),
          SizedBox(height: t.space.gap),
          const AppSectionTitle(title: '每份营养'),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      formatNutrient(perServing.calories),
                      style: t.text.numberLarge,
                    ),
                    SizedBox(width: t.space.xs),
                    Padding(
                      padding: EdgeInsets.only(bottom: t.space.xxs),
                      child: Text('kcal / 份', style: t.text.caption),
                    ),
                  ],
                ),
                SizedBox(height: t.space.md),
                Text(
                  '蛋白 ${formatNutrient(perServing.proteinG)} g · '
                  '脂肪 ${formatNutrient(perServing.fatG)} g · '
                  '碳水 ${formatNutrient(perServing.carbsG)} g · '
                  '钠 ${formatNutrient(perServing.sodiumMg)} mg',
                  style: t.text.body.copyWith(height: 1.5),
                ),
                SizedBox(height: t.space.sm),
                Text(
                  '总重 ${formatNutrient(totalGrams)} g · '
                  '总热量 ${formatNutrient(totalKcal)} kcal · '
                  '分成 ${_servingCount <= 0 ? 1 : _servingCount} 份',
                  style: t.text.caption,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _labeledField({required String label, required Widget child}) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: t.text.captionStrong),
        SizedBox(height: t.space.xs),
        child,
      ],
    );
  }
}

class _IngredientPicker extends StatefulWidget {
  const _IngredientPicker({required this.foods});

  final List<Food> foods;

  @override
  State<_IngredientPicker> createState() => _IngredientPickerState();
}

class _IngredientPickerState extends State<_IngredientPicker> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final query = _search.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? widget.foods
        : widget.foods
              .where(
                (food) =>
                    food.name.toLowerCase().contains(query) ||
                    food.pinyin.toLowerCase().contains(query),
              )
              .toList();
    return SizedBox(
      height: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('添加食材', style: t.text.section),
          SizedBox(height: t.space.md),
          TextField(
            controller: _search,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: '搜索食物或拼音',
              prefixIcon: Icon(Icons.search_rounded, size: 21),
            ),
          ),
          SizedBox(height: t.space.sm),
          Expanded(
            child: filtered.isEmpty
                ? Center(child: Text('没有找到匹配的食物', style: t.text.caption))
                : ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: t.space.hairline, color: t.divider),
                    itemBuilder: (context, index) {
                      final food = filtered[index];
                      return Material(
                        color: Colors.transparent,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(food.name, style: t.text.bodyStrong),
                          subtitle: Text(
                            '${food.category} · '
                            '${formatNutrient(food.caloriesPer100g)} kcal/100g · '
                            '默认 ${food.portionLabel}',
                            style: t.text.caption,
                          ),
                          onTap: () => Navigator.of(context).pop(food),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _GramsDialog extends StatefulWidget {
  const _GramsDialog({required this.title, required this.initial});

  final String title;
  final double initial;

  @override
  State<_GramsDialog> createState() => _GramsDialogState();
}

class _GramsDialogState extends State<_GramsDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: formatEditableNumber(widget.initial),
  );
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: const [
              DecimalTextInputFormatter(maxIntegerDigits: 4),
            ],
            decoration: InputDecoration(
              labelText: '克数',
              suffixText: 'g',
              errorText: _errorText,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final grams = parseInputNumber(_controller.text);
            final invalid = validatePortionGrams(grams);
            if (invalid != null) {
              setState(() => _errorText = invalid);
              return;
            }
            Navigator.pop(context, grams);
          },
          child: const Text('确定'),
        ),
      ],
      backgroundColor: t.card,
    );
  }
}
