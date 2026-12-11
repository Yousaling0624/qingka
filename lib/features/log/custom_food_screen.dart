import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/widgets/common.dart';

const _customCategories = [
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

class CustomFoodScreen extends ConsumerStatefulWidget {
  const CustomFoodScreen({super.key});

  @override
  ConsumerState<CustomFoodScreen> createState() => _CustomFoodScreenState();
}

class _CustomFoodScreenState extends ConsumerState<CustomFoodScreen> {
  final _name = TextEditingController();
  final _calories = TextEditingController();
  final _protein = TextEditingController();
  final _fat = TextEditingController();
  final _carbs = TextEditingController();
  final _sodium = TextEditingController();
  final _portionGrams = TextEditingController(text: '100');
  final _portionLabel = TextEditingController(text: '1 份');

  String _category = '菜品';
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _calories.dispose();
    _protein.dispose();
    _fat.dispose();
    _carbs.dispose();
    _sodium.dispose();
    _portionGrams.dispose();
    _portionLabel.dispose();
    super.dispose();
  }

  double _value(TextEditingController controller) =>
      double.tryParse(controller.text.trim()) ?? 0;

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final calories = _value(_calories);
    final protein = _value(_protein);
    final fat = _value(_fat);
    final carbs = _value(_carbs);
    final sodium = _value(_sodium);
    final portion = _value(_portionGrams);

    if (name.isEmpty) {
      showAppSnack(context, '给食物起个名字', error: true);
      return;
    }
    if (calories < 0 || protein < 0 || fat < 0 || carbs < 0 || sodium < 0) {
      showAppSnack(context, '营养值不能是负数', error: true);
      return;
    }
    if (calories == 0) {
      showAppSnack(context, '每 100g 热量不能为 0', error: true);
      return;
    }
    if (portion <= 0 || portion > 3000) {
      showAppSnack(context, '默认份量请在 1–3000g 之间', error: true);
      return;
    }

    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final label = _portionLabel.text.trim().isEmpty
          ? '1 份'
          : _portionLabel.text.trim();
      await ref
          .read(databaseProvider)
          .addCustomFood(
            FoodsCompanion.insert(
              id: const Uuid().v4(),
              name: name,
              pinyin: const Value(''),
              category: _category,
              caloriesPer100g: calories,
              proteinPer100g: protein,
              fatPer100g: fat,
              carbsPer100g: carbs,
              sodiumPer100g: sodium,
              defaultPortionGrams: Value(portion),
              portionLabel: Value(label),
              source: const Value('custom'),
              isCustom: const Value(true),
            ),
          );
      ref.invalidate(foodsProvider);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text('已创建自定义食物：$name')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '保存失败：$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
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
                    const Expanded(
                      child: Text(
                        '自定义食物',
                        style: TextStyle(
                          fontSize: AppFontSizes.s21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    FilledButton(
                      onPressed: _saving ? null : _save,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 38),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.s18,
                        ),
                      ),
                      child: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('保存'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.s20,
                    AppSpacing.s10,
                    AppSpacing.s20,
                    AppSpacing.s32,
                  ),
                  children: [
                    GlassCard(
                      radius: AppRadii.r24,
                      padding: const EdgeInsets.all(AppSpacing.s16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: _name,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: '名称',
                              hintText: '例如：妈妈做的番茄炒蛋',
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s12),
                          DropdownButtonFormField<String>(
                            initialValue: _category,
                            decoration: const InputDecoration(labelText: '分类'),
                            dropdownColor: AppColors.surface,
                            items: [
                              for (final category in _customCategories)
                                DropdownMenuItem(
                                  value: category,
                                  child: Text(category),
                                ),
                            ],
                            onChanged: (value) {
                              if (value != null) {
                                setState(() => _category = value);
                              }
                            },
                          ),
                          const SizedBox(height: AppSpacing.s12),
                          Row(
                            children: [
                              Expanded(
                                child: _numberField(
                                  _calories,
                                  '热量',
                                  'kcal / 100g',
                                ),
                              ),
                              const SizedBox(width: AppSpacing.s10),
                              Expanded(
                                child: _numberField(
                                  _protein,
                                  '蛋白质',
                                  'g / 100g',
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.s12),
                          Row(
                            children: [
                              Expanded(
                                child: _numberField(_fat, '脂肪', 'g / 100g'),
                              ),
                              const SizedBox(width: AppSpacing.s10),
                              Expanded(
                                child: _numberField(_carbs, '碳水', 'g / 100g'),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.s12),
                          _numberField(_sodium, '钠', 'mg / 100g'),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    GlassCard(
                      radius: AppRadii.r24,
                      padding: const EdgeInsets.all(AppSpacing.s16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '默认份量',
                            style: TextStyle(
                              fontSize: AppFontSizes.s14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s10),
                          Row(
                            children: [
                              Expanded(
                                child: _numberField(_portionGrams, '克数', 'g'),
                              ),
                              const SizedBox(width: AppSpacing.s10),
                              Expanded(
                                child: TextField(
                                  controller: _portionLabel,
                                  decoration: const InputDecoration(
                                    labelText: '描述',
                                    hintText: '1 碗 / 1 份',
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.s8),
                          const Text(
                            '添加时会默认使用这个份量，仍然可以临时修改。',
                            style: TextStyle(
                              fontSize: AppFontSizes.s10_5,
                              color: AppColors.muted,
                              height: 1.5,
                            ),
                          ),
                        ],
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

  Widget _numberField(
    TextEditingController controller,
    String label,
    String suffix,
  ) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label, suffixText: suffix),
    );
  }
}
