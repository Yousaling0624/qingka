import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/common.dart';

const _categories = [
  '全部',
  '主食',
  '肉蛋',
  '水产',
  '蔬菜',
  '水果',
  '豆奶',
  '菜品',
  '汤粥',
  '零食',
  '饮品',
  '调味',
];

class AddFoodScreen extends ConsumerStatefulWidget {
  const AddFoodScreen({super.key, required this.mealType, required this.day});

  final String mealType;
  final DateTime day;

  @override
  ConsumerState<AddFoodScreen> createState() => _AddFoodScreenState();
}

class _AddFoodScreenState extends ConsumerState<AddFoodScreen> {
  final _search = TextEditingController();
  String _category = '全部';

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(
      () => ref.read(foodSearchQueryProvider.notifier).set(''),
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = ref.watch(foodSearchResultsProvider);
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.s16,
                  AppSpacing.s8,
                  AppSpacing.s16,
                  AppSpacing.s4,
                ),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: '返回',
                      onTap: () => context.pop(),
                    ),
                    const SizedBox(width: AppSpacing.s12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '添加食物',
                            style: TextStyle(
                              fontSize: AppFontSizes.s21,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '${formatDateCn(widget.day)} · ${mealTypeLabel(widget.mealType)}',
                            style: const TextStyle(
                              fontSize: AppFontSizes.s11,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    GlassIconButton(
                      icon: Icons.camera_alt_rounded,
                      tooltip: '拍照识别',
                      onTap: () {
                        final day = Uri.encodeComponent(
                          widget.day.toIso8601String(),
                        );
                        context.push('/photo?meal=${widget.mealType}&day=$day');
                      },
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.s20,
                  AppSpacing.s12,
                  AppSpacing.s20,
                  AppSpacing.s0,
                ),
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onChanged: (value) {
                    setState(() {});
                    ref.read(foodSearchQueryProvider.notifier).set(value);
                  },
                  decoration: InputDecoration(
                    hintText: '搜索食物、菜品或拼音',
                    prefixIcon: const Icon(Icons.search_rounded, size: 21),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            onPressed: () {
                              _search.clear();
                              ref
                                  .read(foodSearchQueryProvider.notifier)
                                  .set('');
                              setState(() {});
                            },
                            icon: const Icon(Icons.close_rounded, size: 19),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.s10),
              SizedBox(
                height: 38,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.s20,
                  ),
                  scrollDirection: Axis.horizontal,
                  itemCount: _categories.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(width: AppSpacing.s8),
                  itemBuilder: (context, index) {
                    final category = _categories[index];
                    return GlassPill(
                      label: category,
                      selected: _category == category,
                      onTap: () => setState(() => _category = category),
                    );
                  },
                ),
              ),
              const SizedBox(height: AppSpacing.s10),
              Expanded(
                child: results.when(
                  loading: () => const Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.mint,
                    ),
                  ),
                  error: (error, _) => Center(
                    child: Text(
                      '加载失败：$error',
                      style: const TextStyle(color: AppColors.orange),
                    ),
                  ),
                  data: (foods) {
                    final filtered = _category == '全部'
                        ? foods
                        : foods
                              .where((food) => food.category == _category)
                              .toList();
                    if (filtered.isEmpty) {
                      return const EmptyState(
                        icon: Icons.search_off_rounded,
                        title: '没有找到',
                        message: '换个关键词，或创建一个自定义食物。',
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.s20,
                        AppSpacing.s2,
                        AppSpacing.s20,
                        AppSpacing.s20,
                      ),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.s8),
                      itemBuilder: (context, index) {
                        final food = filtered[index];
                        return _FoodRow(
                          food: food,
                          onTap: () => showPortionSheet(
                            context,
                            food,
                            widget.mealType,
                            widget.day,
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(
                  AppSpacing.s20,
                  AppSpacing.s4,
                  AppSpacing.s20,
                  AppSpacing.s12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => context.push('/food/new'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 46),
                        ),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('自定义食物'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          final day = Uri.encodeComponent(
                            widget.day.toIso8601String(),
                          );
                          context.push(
                            '/photo?meal=${widget.mealType}&day=$day',
                          );
                        },
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 46),
                        ),
                        icon: const Icon(Icons.camera_alt_rounded, size: 18),
                        label: const Text('拍照识别'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FoodRow extends StatelessWidget {
  const _FoodRow({required this.food, required this.onTap});

  final Food food;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.r18),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.s14,
            vertical: AppSpacing.s12,
          ),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.045),
            borderRadius: BorderRadius.circular(AppRadii.r18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _categoryColor(food.category).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadii.r12),
                ),
                child: Text(
                  food.name.isEmpty ? '?' : food.name.substring(0, 1),
                  style: TextStyle(
                    fontSize: AppFontSizes.s16,
                    fontWeight: FontWeight.w700,
                    color: _categoryColor(food.category),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      food.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: AppFontSizes.s14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s3),
                    Text(
                      '${food.category} · ${food.caloriesPer100g.round()} kcal/100g · 蛋白 ${food.proteinPer100g.round()}g',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: AppFontSizes.s10_5,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.s8),
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: AppColors.mint.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(AppRadii.r10),
                ),
                child: const Icon(
                  Icons.add_rounded,
                  size: 19,
                  color: AppColors.mint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _categoryColor(String category) => switch (category) {
    '主食' => AppColors.orange,
    '肉蛋' => AppColors.pink,
    '水产' => AppColors.blue,
    '蔬菜' => AppColors.mint,
    '水果' => AppColors.yellow,
    '豆奶' => AppColors.purple,
    '汤粥' => AppColors.sky,
    _ => AppColors.mint,
  };
}

Future<void> showPortionSheet(
  BuildContext context,
  Food food,
  String mealType,
  DateTime day,
) async {
  await showGlassSheet<void>(
    context,
    _PortionSheet(food: food, initialMeal: mealType, day: day),
  );
}

class _PortionSheet extends ConsumerStatefulWidget {
  const _PortionSheet({
    required this.food,
    required this.initialMeal,
    required this.day,
  });

  final Food food;
  final String initialMeal;
  final DateTime day;

  @override
  ConsumerState<_PortionSheet> createState() => _PortionSheetState();
}

class _PortionSheetState extends ConsumerState<_PortionSheet> {
  late final TextEditingController _grams;
  late String _meal;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _grams = TextEditingController(
      text: widget.food.defaultPortionGrams.round().toString(),
    );
    _meal = widget.initialMeal;
  }

  @override
  void dispose() {
    _grams.dispose();
    super.dispose();
  }

  double get _gramsValue =>
      double.tryParse(_grams.text.trim()) ?? widget.food.defaultPortionGrams;

  double get _ratio => _gramsValue / 100;

  DateTime get _eatenAt {
    final now = DateTime.now();
    if (isSameDay(widget.day, now)) return now;
    final hour = switch (_meal) {
      'breakfast' => 8,
      'lunch' => 12,
      'dinner' => 18,
      _ => 15,
    };
    return DateTime(widget.day.year, widget.day.month, widget.day.day, hour);
  }

  @override
  Widget build(BuildContext context) {
    final food = widget.food;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          food.name,
          style: const TextStyle(
            fontSize: AppFontSizes.s22,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: AppSpacing.s4),
        Text(
          '${food.category} · 每 100g ${food.caloriesPer100g.round()} kcal',
          style: const TextStyle(
            fontSize: AppFontSizes.s11_5,
            color: AppColors.muted,
          ),
        ),
        const SizedBox(height: AppSpacing.s16),
        Wrap(
          spacing: AppSpacing.s8,
          runSpacing: 8,
          children: [
            for (final meal in const ['breakfast', 'lunch', 'dinner', 'snack'])
              GlassPill(
                label: mealTypeLabel(meal),
                selected: _meal == meal,
                onTap: () => setState(() => _meal = meal),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.s14),
        TextField(
          controller: _grams,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: '份量',
            suffixText: 'g',
            helperText: '默认一份约 ${food.portionLabel}',
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: AppSpacing.s10),
        Wrap(
          spacing: AppSpacing.s8,
          runSpacing: 8,
          children: [
            GlassPill(
              label: '一份 ${food.portionLabel}',
              onTap: () => setState(
                () => _grams.text = food.defaultPortionGrams.round().toString(),
              ),
            ),
            GlassPill(
              label: '半份',
              onTap: () => setState(
                () => _grams.text = (food.defaultPortionGrams / 2)
                    .round()
                    .toString(),
              ),
            ),
            GlassPill(
              label: '100g',
              onTap: () => setState(() => _grams.text = '100'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.s16),
        Container(
          padding: const EdgeInsets.all(AppSpacing.s14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(AppRadii.r16),
          ),
          child: Row(
            children: [
              Expanded(
                child: StatColumn(
                  label: '热量',
                  value: '${(food.caloriesPer100g * _ratio).round()}',
                  unit: 'kcal',
                  color: AppColors.mint,
                ),
              ),
              Expanded(
                child: StatColumn(
                  label: '蛋白',
                  value: '${(food.proteinPer100g * _ratio).round()}',
                  unit: 'g',
                ),
              ),
              Expanded(
                child: StatColumn(
                  label: '脂肪',
                  value: '${(food.fatPer100g * _ratio).round()}',
                  unit: 'g',
                ),
              ),
              Expanded(
                child: StatColumn(
                  label: '碳水',
                  value: '${(food.carbsPer100g * _ratio).round()}',
                  unit: 'g',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.s8),
        Text(
          '钠 ${(food.sodiumPer100g * _ratio).round()} mg',
          style: const TextStyle(
            fontSize: AppFontSizes.s11,
            color: AppColors.muted,
          ),
        ),
        const SizedBox(height: AppSpacing.s16),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.add_rounded, size: 19),
            label: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text('添加到${mealTypeLabel(_meal)}'),
          ),
        ),
      ],
    );
  }

  Future<void> _save() async {
    final grams = _gramsValue;
    if (grams <= 0 || grams > 3000) {
      showAppSnack(context, '请输入 1–3000g 的份量', error: true);
      return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final food = widget.food;
      final ratio = grams / 100;
      final calories = food.caloriesPer100g * ratio;
      await ref
          .read(databaseProvider)
          .addMealEntry(
            MealEntriesCompanion.insert(
              id: const Uuid().v4(),
              eatenAt: _eatenAt,
              mealType: _meal,
              foodId: Value(food.id),
              name: food.name,
              grams: grams,
              calories: calories,
              proteinG: food.proteinPer100g * ratio,
              fatG: food.fatPer100g * ratio,
              carbsG: food.carbsPer100g * ratio,
              sodiumMg: food.sodiumPer100g * ratio,
            ),
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(content: Text('已添加 ${food.name} · ${calories.round()} kcal')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '添加失败：$e', error: true);
    }
  }
}
