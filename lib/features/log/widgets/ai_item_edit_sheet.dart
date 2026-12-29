import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/models.dart';
import '../../../core/providers.dart';
import '../../../core/services/ai_service.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/number_format.dart';
import '../../../core/widgets/bento.dart';
import '../../../core/widgets/common.dart';

/// Compact gram-only dialog used by photo recognition and conversational
/// logging to rescale an item in place.
class PortionGramsDialog extends StatefulWidget {
  const PortionGramsDialog({
    super.key,
    required this.title,
    required this.initial,
  });

  final String title;
  final String initial;

  @override
  State<PortionGramsDialog> createState() => _PortionGramsDialogState();
}

class _PortionGramsDialogState extends State<PortionGramsDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: '可食部分', suffixText: 'g'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, double.tryParse(_controller.text.trim())),
          child: const Text('确定'),
        ),
      ],
    );
  }
}

/// Bottom sheet for editing one AI-recognized or described food item.
///
/// Changing grams rescales nutrition proportionally until the user edits a
/// nutrition field by hand; "按菜名重新估算" resolves the name against the
/// local food library first and falls back to the AI estimate.
class AiItemEditSheet extends ConsumerStatefulWidget {
  const AiItemEditSheet({
    super.key,
    required this.item,
    this.title = '修改识别结果',
    this.subtitle = '识别错了可以改菜名、份量和营养；改完菜名可以重新估算。',
    this.confirmLabel = '保存修改',
  });

  final AiFoodItem item;
  final String title;
  final String subtitle;
  final String confirmLabel;

  @override
  ConsumerState<AiItemEditSheet> createState() => _AiItemEditSheetState();
}

class _AiItemEditSheetState extends ConsumerState<AiItemEditSheet> {
  late final TextEditingController _name;
  late final TextEditingController _grams;
  late final TextEditingController _calories;
  late final TextEditingController _protein;
  late final TextEditingController _fat;
  late final TextEditingController _carbs;
  late final TextEditingController _sodium;
  late AiFoodItem _baseItem;
  bool _manualNutrition = false;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _baseItem = widget.item;
    _name = TextEditingController(text: widget.item.name);
    _grams = TextEditingController(
      text: formatEditableNumber(widget.item.grams),
    );
    _calories = TextEditingController(
      text: formatEditableNumber(widget.item.calories),
    );
    _protein = TextEditingController(
      text: formatEditableNumber(widget.item.proteinG),
    );
    _fat = TextEditingController(text: formatEditableNumber(widget.item.fatG));
    _carbs = TextEditingController(
      text: formatEditableNumber(widget.item.carbsG),
    );
    _sodium = TextEditingController(
      text: formatEditableNumber(widget.item.sodiumMg),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _grams.dispose();
    _calories.dispose();
    _protein.dispose();
    _fat.dispose();
    _carbs.dispose();
    _sodium.dispose();
    super.dispose();
  }

  double _scaleForGrams(double grams) {
    if (_baseItem.grams <= 0) return 1;
    final scale = grams / _baseItem.grams;
    return scale.isFinite && scale > 0 ? scale : 1;
  }

  void _recalculateFromPortion() {
    final grams = parseInputNumber(_grams.text);
    if (grams == null || grams <= 0 || grams > 3000) return;
    final scale = _scaleForGrams(grams);
    _calories.text = formatEditableNumber(_baseItem.calories * scale);
    _protein.text = formatEditableNumber(_baseItem.proteinG * scale);
    _fat.text = formatEditableNumber(_baseItem.fatG * scale);
    _carbs.text = formatEditableNumber(_baseItem.carbsG * scale);
    _sodium.text = formatEditableNumber(_baseItem.sodiumMg * scale);
  }

  void _onPortionChanged(String _) {
    setState(() {
      if (!_manualNutrition) _recalculateFromPortion();
    });
  }

  void _onNutritionChanged(String _) {
    setState(() => _manualNutrition = true);
  }

  void _resetNutrition() {
    setState(() {
      _manualNutrition = false;
      _recalculateFromPortion();
    });
  }

  Future<void> _reestimate() async {
    if (_loading) return;
    final name = _name.text.trim();
    final grams = double.tryParse(_grams.text.trim());
    if (name.isEmpty) {
      setState(() => _error = '先输入菜名');
      return;
    }
    if (grams == null || grams <= 0 || grams > 3000) {
      setState(() => _error = '份量请输入 1–3000g');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final config = await ref.read(aiConfigProvider.future);
      final result = await ref
          .read(foodLibraryServiceProvider)
          .lookupByName(name: name, grams: grams, config: config);
      if (!mounted) return;
      if (result == null) {
        final hint = config.engine == AiEngine.local
            ? '没有找到这道菜，且本地模型尚未就绪；请到「我的 → AI 功能」切回云端 API 或下载本地模型。'
            : !config.enabled
            ? '没有找到这道菜，AI 功能已关闭；请到「我的 → AI 功能」重新启用。'
            : '没有找到这道菜，请检查菜名，或在「我的 → AI 功能」配置 API Key / 下载本地模型。';
        setState(() {
          _loading = false;
          _error = hint;
        });
        return;
      }
      final item = result.item;
      setState(() {
        _loading = false;
        _baseItem = item;
        _manualNutrition = false;
        _calories.text = formatEditableNumber(item.calories);
        _protein.text = formatEditableNumber(item.proteinG);
        _fat.text = formatEditableNumber(item.fatG);
        _carbs.text = formatEditableNumber(item.carbsG);
        _sodium.text = formatEditableNumber(item.sodiumMg);
      });
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '估算失败：$e';
      });
    }
  }

  void _submit() {
    final name = _name.text.trim();
    final grams = parseInputNumber(_grams.text);
    final calories = parseInputNumber(_calories.text);
    final protein = parseInputNumber(_protein.text);
    final fat = parseInputNumber(_fat.text);
    final carbs = parseInputNumber(_carbs.text);
    final sodium = parseInputNumber(_sodium.text);
    if (name.isEmpty || grams == null || grams <= 0 || grams > 3000) {
      setState(() => _error = '请填写名称和 1–3000g 的份量');
      return;
    }
    if (calories == null ||
        protein == null ||
        fat == null ||
        carbs == null ||
        sodium == null) {
      setState(() => _error = '营养值需要是正数，热量必须大于 0');
      return;
    }
    if (calories <= 0 || protein < 0 || fat < 0 || carbs < 0 || sodium < 0) {
      setState(() => _error = '营养值需要是正数，热量必须大于 0');
      return;
    }
    final base = _baseItem;
    final scale = _scaleForGrams(grams);
    // Household wording and the library tag only stay valid while the name
    // still refers to the same base item and nutrition was not hand-edited.
    final nameMatchesBase = name == base.name.trim();
    final scaledQuantity = nameMatchesBase && base.quantity != null
        ? base.quantity! * scale
        : null;
    final quantity = scaledQuantity != null && scaledQuantity > 0
        ? scaledQuantity
        : null;
    Navigator.pop(
      context,
      AiFoodItem(
        name: name,
        grams: grams,
        calories: calories,
        proteinG: protein,
        fatG: fat,
        carbsG: carbs,
        sodiumMg: sodium,
        confidence: widget.item.confidence,
        gramsMin: base.gramsMin == null ? null : base.gramsMin! * scale,
        gramsMax: base.gramsMax == null ? null : base.gramsMax! * scale,
        caloriesMin: base.caloriesMin == null
            ? null
            : base.caloriesMin! * scale,
        caloriesMax: base.caloriesMax == null
            ? null
            : base.caloriesMax! * scale,
        assumptions: widget.item.assumptions,
        category: widget.item.category,
        bbox: widget.item.bbox,
        photoPath: widget.item.photoPath,
        components: [
          for (final component in base.components)
            component.scaledTo(component.grams * scale),
        ],
        quantity: quantity,
        unit: nameMatchesBase ? base.unit : null,
        fromLibrary: nameMatchesBase && base.fromLibrary && !_manualNutrition,
        foodId: nameMatchesBase && !_manualNutrition ? base.foodId : null,
        logOnly: nameMatchesBase ? base.logOnly : false,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.title, style: t.text.section),
        SizedBox(height: t.space.xxxs),
        Text(widget.subtitle, style: t.text.caption),
        SizedBox(height: t.space.lg),
        TextField(
          controller: _name,
          autofocus: true,
          decoration: const InputDecoration(labelText: '食物名称'),
        ),
        SizedBox(height: t.space.md),
        TextField(
          controller: _grams,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: _onPortionChanged,
          decoration: const InputDecoration(labelText: '份量', suffixText: 'g'),
        ),
        SizedBox(height: t.space.md),
        Row(
          children: [
            Text('营养', style: t.text.captionStrong),
            const Spacer(),
            if (_manualNutrition)
              TextButton(
                onPressed: _loading ? null : _resetNutrition,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 30),
                  padding: EdgeInsets.symmetric(horizontal: t.space.xs),
                ),
                child: const Text('按份量重算'),
              ),
          ],
        ),
        SizedBox(height: t.space.xs),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _calories,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: _onNutritionChanged,
                decoration: const InputDecoration(
                  labelText: '热量',
                  suffixText: 'kcal',
                ),
              ),
            ),
            SizedBox(width: t.space.sm),
            Expanded(
              child: TextField(
                controller: _protein,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: _onNutritionChanged,
                decoration: const InputDecoration(
                  labelText: '蛋白',
                  suffixText: 'g',
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.md),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _fat,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: _onNutritionChanged,
                decoration: const InputDecoration(
                  labelText: '脂肪',
                  suffixText: 'g',
                ),
              ),
            ),
            SizedBox(width: t.space.sm),
            Expanded(
              child: TextField(
                controller: _carbs,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: _onNutritionChanged,
                decoration: const InputDecoration(
                  labelText: '碳水',
                  suffixText: 'g',
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.md),
        TextField(
          controller: _sodium,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: _onNutritionChanged,
          decoration: const InputDecoration(labelText: '钠', suffixText: 'mg'),
        ),
        SizedBox(height: t.space.xs),
        Text(
          _manualNutrition
              ? '营养已手动调整；改份量不会覆盖，可点「按份量重算」恢复。'
              : '改份量会自动按比例重算营养，也可以直接改营养数值。',
          style: t.text.caption,
        ),
        if (_error != null) ...[
          SizedBox(height: t.space.sm),
          InlineNotice(
            message: _error!,
            icon: Icons.info_outline_rounded,
            color: t.warningStrong,
          ),
        ],
        SizedBox(height: t.space.md),
        PillButton(
          label: '按菜名重新估算',
          icon: Icons.auto_awesome_rounded,
          style: PillButtonStyle.secondary,
          expand: true,
          loading: _loading,
          onPressed: _loading ? null : _reestimate,
        ),
        SizedBox(height: t.space.lg),
        Row(
          children: [
            Expanded(
              child: PillButton(
                label: '取消',
                style: PillButtonStyle.secondary,
                height: AppMetrics.primaryButtonHeight,
                expand: true,
                onPressed: _loading ? null : () => Navigator.pop(context),
              ),
            ),
            SizedBox(width: t.space.md),
            Expanded(
              child: PillButton(
                label: widget.confirmLabel,
                style: PillButtonStyle.primary,
                height: AppMetrics.primaryButtonHeight,
                expand: true,
                onPressed: _loading ? null : _submit,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
