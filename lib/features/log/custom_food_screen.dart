import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/services/ai_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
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
  bool _estimating = false;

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

  static String _number(num value) {
    final rounded = (value * 10).roundToDouble() / 10;
    return rounded == rounded.roundToDouble()
        ? rounded.round().toString()
        : rounded.toString();
  }

  /// Fills the per-100g nutrition fields from the local library or the model.
  /// Users still see and can adjust every value afterwards.
  Future<void> _estimate() async {
    if (_estimating) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      showAppSnack(context, '先填写食物名称', error: true);
      return;
    }
    setState(() => _estimating = true);
    try {
      final config = await ref.read(aiConfigProvider.future);
      final result = await ref
          .read(foodLibraryServiceProvider)
          .lookupByName(name: name, grams: 100, config: config);
      if (!mounted) return;
      if (result == null) {
        setState(() => _estimating = false);
        showAppSnack(
          context,
          '本地食物库没有这道菜，可先到「我的 → AI 功能」配置，或手动填写营养',
          error: true,
        );
        return;
      }
      final item = result.item;
      setState(() {
        _calories.text = _number(item.calories);
        _protein.text = _number(item.proteinG);
        _fat.text = _number(item.fatG);
        _carbs.text = _number(item.carbsG);
        _sodium.text = _number(item.sodiumMg);
        final category = item.category;
        if (category != null && _customCategories.contains(category)) {
          _category = category;
        }
        _estimating = false;
      });
      showAppSnack(
        context,
        result.fromLibrary ? '已从本地食物库填入，可继续微调' : '已填入 AI 估算值，可继续微调',
      );
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() => _estimating = false);
      showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _estimating = false);
      showAppSnack(context, '估算失败：$e', error: true);
    }
  }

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
    final t = context.tokens;
    return AppDetailScaffold(
      title: '自定义食物',
      onBack: () => context.pop(),
      bottomBar: PillButton(
        label: '保存',
        style: PillButtonStyle.primary,
        icon: Icons.check_rounded,
        expand: true,
        loading: _saving,
        onPressed: _saving ? null : _save,
      ),
      children: [
        const AppSectionTitle(title: '食物信息'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _labeledField(
                label: '名称',
                child: TextField(
                  controller: _name,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(hintText: '例如：妈妈做的番茄炒蛋'),
                ),
              ),
              SizedBox(height: t.space.md),
              _labeledField(
                label: '分类',
                child: DropdownButtonFormField<String>(
                  initialValue: _category,
                  isExpanded: true,
                  decoration: const InputDecoration(),
                  dropdownColor: t.card,
                  items: [
                    for (final category in _customCategories)
                      DropdownMenuItem(value: category, child: Text(category)),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _category = value);
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.gap),
        const AppSectionTitle(title: '每 100g 营养'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: _numberField(_calories, '热量', 'kcal / 100g')),
                  SizedBox(width: t.space.md),
                  Expanded(child: _numberField(_protein, '蛋白质', 'g / 100g')),
                ],
              ),
              SizedBox(height: t.space.md),
              Row(
                children: [
                  Expanded(child: _numberField(_fat, '脂肪', 'g / 100g')),
                  SizedBox(width: t.space.md),
                  Expanded(child: _numberField(_carbs, '碳水', 'g / 100g')),
                ],
              ),
              SizedBox(height: t.space.md),
              _numberField(_sodium, '钠', 'mg / 100g'),
              SizedBox(height: t.space.md),
              PillButton(
                label: '用 AI 根据菜名估算',
                icon: Icons.auto_awesome_rounded,
                style: PillButtonStyle.secondary,
                expand: true,
                loading: _estimating,
                onPressed: _estimating ? null : _estimate,
              ),
              SizedBox(height: t.space.xs),
              Text('会先查本地食物库，找不到再让 AI 估算；填入后仍可手动微调。', style: t.text.caption),
            ],
          ),
        ),
        SizedBox(height: t.space.gap),
        const AppSectionTitle(title: '默认份量'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _numberField(_portionGrams, '克数', 'g')),
                  SizedBox(width: t.space.md),
                  Expanded(
                    child: _labeledField(
                      label: '描述',
                      child: TextField(
                        controller: _portionLabel,
                        decoration: const InputDecoration(
                          hintText: '1 碗 / 1 份',
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: t.space.sm),
              Text('添加时会默认使用这个份量，仍然可以临时修改。', style: t.text.caption),
            ],
          ),
        ),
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

  Widget _numberField(
    TextEditingController controller,
    String label,
    String suffix,
  ) {
    return _labeledField(
      label: label,
      child: TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(suffixText: suffix),
      ),
    );
  }
}
