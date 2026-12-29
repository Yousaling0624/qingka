import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/db/app_database.dart';
import '../../core/models/food_units.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/repositories/food_repository.dart';
import '../../core/services/ai_service.dart';
import '../../core/services/barcode_food_service.dart';
import '../../core/services/food_library_service.dart';
import '../../core/services/online_food_search_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/food_source.dart';
import '../../core/utils/number_format.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import 'widgets/library_match_panel.dart';
import '../../core/widgets/number_input_formatter.dart';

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

/// Route payload for opening [CustomFoodScreen] pre-bound to a scanned barcode
/// and/or prefilled with catalog nutrition values.
class CustomFoodDraft {
  const CustomFoodDraft({
    this.existing,
    this.prefill,
    this.barcode,
    this.autoEstimate = false,
    this.autoLabel = false,
    this.autoPhoto = false,
  });

  final Food? existing;
  final Food? prefill;
  final String? barcode;

  /// When true and no nutrition was prefilled, runs AI/library estimation once
  /// after the first frame so scanned barcodes without catalog nutrition can
  /// be filled in one step.
  final bool autoEstimate;

  /// When true, opens the "拍包装营养表" photo picker right after the first
  /// frame (used when a scanned barcode is not in any catalog).
  final bool autoLabel;

  /// When true, opens the "拍照添加" photo picker right after the first frame.
  final bool autoPhoto;
}

class CustomFoodScreen extends ConsumerStatefulWidget {
  const CustomFoodScreen({
    super.key,
    this.existing,
    this.prefill,
    this.barcode,
    this.autoEstimate = false,
    this.autoLabel = false,
    this.autoPhoto = false,
  });

  /// When set, the form edits this food in place instead of creating a new one.
  final Food? existing;

  /// Optional initial values for a new food (for example from barcode lookup).
  final Food? prefill;

  /// Optional normalized barcode to bind the saved food id (`barcode-<code>`).
  final String? barcode;

  final bool autoEstimate;
  final bool autoLabel;
  final bool autoPhoto;

  @override
  ConsumerState<CustomFoodScreen> createState() => _CustomFoodScreenState();
}

class _UnitDraft {
  final label = TextEditingController();
  final grams = TextEditingController();

  void dispose() {
    label.dispose();
    grams.dispose();
  }
}

class _OnlineFillPick {
  const _OnlineFillPick(this.candidate);
  final OnlineFoodCandidate candidate;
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
  final List<_UnitDraft> _units = [];

  String _category = '菜品';
  bool _saving = false;
  bool _estimating = false;
  bool _recognizing = false;
  bool _readingLabel = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.existing ?? widget.prefill;
    if (initial != null) _fillInitial(initial);
    _scheduleAutoAction(initial);
  }

  void _fillInitial(Food initial) {
    _name.text = initial.name;
    _category = initial.category;
    if (initial.caloriesPer100g > 0 || widget.existing != null) {
      _calories.text = formatEditableNumber(initial.caloriesPer100g);
    }
    if (initial.proteinPer100g > 0 || widget.existing != null) {
      _protein.text = formatEditableNumber(initial.proteinPer100g);
    }
    if (initial.fatPer100g > 0 || widget.existing != null) {
      _fat.text = formatEditableNumber(initial.fatPer100g);
    }
    if (initial.carbsPer100g > 0 || widget.existing != null) {
      _carbs.text = formatEditableNumber(initial.carbsPer100g);
    }
    if (initial.sodiumPer100g > 0 || widget.existing != null) {
      _sodium.text = formatEditableNumber(initial.sodiumPer100g);
    }
    _portionGrams.text = formatEditableNumber(initial.defaultPortionGrams);
    _portionLabel.text = initial.portionLabel;
    final units = resolveFoodUnits(
      unitsJson: initial.unitsJson,
      portionLabel: initial.portionLabel,
      portionGrams: initial.defaultPortionGrams,
    );
    for (final unit in units) {
      final draft = _UnitDraft();
      draft.label.text = unit.label;
      draft.grams.text = formatEditableNumber(unit.grams);
      _units.add(draft);
    }
  }

  /// Runs the photo/label/estimate helper once after the first frame when the
  /// screen was opened from a scanned barcode that needs filling in.
  void _scheduleAutoAction(Food? initial) {
    final autoEstimate =
        widget.autoEstimate &&
        widget.existing == null &&
        initial != null &&
        initial.caloriesPer100g == 0;
    if (!widget.autoLabel && !widget.autoPhoto && !autoEstimate) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoLabel) {
        _addFromLabel();
      } else if (widget.autoPhoto) {
        _addFromPhoto();
      } else {
        _estimate(silent: true);
      }
    });
  }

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
    for (final unit in _units) {
      unit.dispose();
    }
    super.dispose();
  }

  double _value(TextEditingController controller) =>
      double.tryParse(controller.text.trim()) ?? 0;

  /// Scanned barcode products are saved under `barcode-<code>` ids and can be
  /// zero-calorie (plain water, zero-calorie drinks). Manual custom foods still
  /// require a calorie figure.
  bool get _allowsZeroCalories {
    final barcode = widget.barcode;
    if (barcode != null &&
        BarcodeFoodService.normalizeBarcode(barcode).isNotEmpty) {
      return true;
    }
    return widget.existing?.id.startsWith(BarcodeFoodService.foodIdPrefix) ??
        false;
  }

  static String _number(num value) {
    final rounded = (value * 10).roundToDouble() / 10;
    return rounded == rounded.roundToDouble()
        ? rounded.round().toString()
        : rounded.toString();
  }

  /// Fills nutrition, default portion and units from the local library or
  /// the model. Users still see and can adjust every value afterwards.
  Future<void> _estimate({bool silent = false}) async {
    if (_estimating || _recognizing || _readingLabel) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      if (!silent) showAppSnack(context, '先填写食物名称', error: true);
      return;
    }
    setState(() => _estimating = true);
    try {
      final config = await ref.read(aiConfigProvider.future);
      final suggestion = await ref
          .read(foodLibraryServiceProvider)
          .suggestByName(name: name, config: config);
      if (!mounted) return;
      if (suggestion == null) {
        setState(() => _estimating = false);
        if (silent) return;
        final hint = config.engine == AiEngine.local
            ? '本地食物库没有这道菜，且本地模型尚未就绪；可到「我的 → AI 功能」切回云端 API 或到「本地模型」下载模型，也可手动填写营养'
            : !config.enabled
            ? '本地食物库没有这道菜；AI 功能已关闭，可到「我的 → AI 功能」重新启用，也可手动填写营养'
            : '本地食物库没有这道菜，可到「我的 → AI 功能」配置 API Key、切换本地模型或下载本地模型，也可手动填写营养';
        showAppSnack(context, hint, error: true);
        return;
      }
      _applySuggestion(suggestion);
      setState(() => _estimating = false);
      if (silent) return;
      final sourceLabel = foodSourceInfo(suggestion.source).label;
      showAppSnack(
        context,
        suggestion.fromLibrary
            ? '已从本地食物库填入营养、默认份量和单位（$sourceLabel），可继续微调'
            : suggestion.fallbackFromCloud
            ? '云端 API 不可用或未配置，已用本地模型估算并填入营养、默认份量和单位，可继续微调'
            : suggestion.local
            ? '已用本地模型估算填入营养、默认份量和单位，可继续微调'
            : '已按 AI 估算填入营养、默认份量和单位，可继续微调',
      );
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() => _estimating = false);
      if (!silent) showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _estimating = false);
      if (!silent) showAppSnack(context, '估算失败：$e', error: true);
    }
  }

  Future<void> _onlineFill() async {
    final initial = _name.text.trim();
    final result = await showAppSheet<_OnlineFillPick>(
      context,
      OnlineFoodSearchSheet(
        initialQuery: initial,
        onPickCandidate: (candidate, {required saveToLibrary}) {
          Navigator.pop(context, _OnlineFillPick(candidate));
        },
      ),
    );
    if (result == null || !mounted) return;
    final c = result.candidate;
    setState(() {
      _name.text = c.name.trim().isEmpty ? c.displayName : c.name.trim();
      _calories.text = formatEditableNumber(c.caloriesPer100g);
      _protein.text = formatEditableNumber(c.proteinPer100g);
      _fat.text = formatEditableNumber(c.fatPer100g);
      _carbs.text = formatEditableNumber(c.carbsPer100g);
      _sodium.text = formatEditableNumber(c.sodiumPer100g);
      _category = _customCategories.contains(c.category)
          ? c.category
          : _category;
      final portion = c.defaultPortionGrams > 0 ? c.defaultPortionGrams : 100.0;
      _portionGrams.text = formatEditableNumber(portion);
      _portionLabel.text = portion == 100
          ? '100 g'
          : (c.portionLabel.isNotEmpty ? c.portionLabel : '1 份');
    });
    showAppSnack(context, '已从${c.sourceLabel}填入营养（每100g），可继续调整后保存');
  }

  /// Recognizes a food photo and fills the whole form without recording a
  /// meal, so a dish can be saved to the library even when not eaten now.
  Future<void> _addFromPhoto() async {
    if (_recognizing || _estimating || _readingLabel) return;
    final source = await showAppSheet<ImageSource>(
      context,
      const _PhotoSourceSheet(),
    );
    if (source == null || !mounted) return;
    setState(() => _recognizing = true);
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 82,
      );
      if (file == null) {
        if (mounted) setState(() => _recognizing = false);
        return;
      }
      final config = await ref.read(aiConfigProvider.future);
      final result = await ref
          .read(aiServiceProvider)
          .analyzeImage(path: file.path, config: config);
      if (!mounted) return;
      final rawItem = result.items.first;
      if (!result.mock) {
        try {
          final local = await ref
              .read(foodLibraryServiceProvider)
              .suggestByName(name: rawItem.name, config: config);
          if (local != null && local.fromLibrary) {
            _applySuggestion(local);
            if (!mounted) return;
            setState(() => _recognizing = false);
            showAppSnack(context, '已匹配本地食物库「${local.name}」并填入营养，可继续修改');
            return;
          }
        } catch (_) {
          // Library lookup is best-effort; keep AI estimate on failure.
        }
      }
      final item = rawItem;
      if (!mounted) return;
      final grams = item.grams > 0 ? item.grams : 100.0;
      final units = item.units;
      final portionGrams = units.isNotEmpty ? units.first.grams : grams;
      final label = (item.portionLabel?.trim().isNotEmpty ?? false)
          ? item.portionLabel!.trim()
          : units.isNotEmpty
          ? '1${units.first.label}'
          : '1 份';
      final ratio = 100 / grams;
      final category = item.category;
      _applySuggestion(
        FoodSuggestion(
          name: item.name,
          category: category != null && _customCategories.contains(category)
              ? category
              : '菜品',
          caloriesPer100g: item.calories * ratio,
          proteinPer100g: item.proteinG * ratio,
          fatPer100g: item.fatG * ratio,
          carbsPer100g: item.carbsG * ratio,
          sodiumPer100g: item.sodiumMg * ratio,
          defaultPortionGrams: portionGrams,
          portionLabel: label,
          units: units,
          fromLibrary: false,
          source: 'ai',
          local: result.local,
          fallbackFromCloud: result.fallbackFromCloud,
        ),
      );
      setState(() => _recognizing = false);
      final extra = result.items.length > 1
          ? '，识别到 ${result.items.length} 道菜，已填入第一道「${item.name}」'
          : '「${item.name}」';
      showAppSnack(
        context,
        result.mock
            ? '这是演示识别结果，配置 API Key 或下载本地模型后可识别真实照片；已填入可先修改'
            : result.fallbackFromCloud
            ? '云端 API 不可用或未配置，已自动用本地模型根据照片填入$extra，可继续修改'
            : result.local
            ? '已用本地模型根据照片填入$extra，可继续修改'
            : '已根据照片填入$extra，可继续修改',
      );
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() => _recognizing = false);
      showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _recognizing = false);
      showAppSnack(context, '识别失败：$e', error: true);
    }
  }

  /// Reads a packaged nutrition label photo and fills per-100g nutrition plus
  /// the serving/units without creating a meal entry.
  Future<void> _addFromLabel() async {
    if (_readingLabel || _recognizing || _estimating) return;
    final source = await showAppSheet<ImageSource>(
      context,
      const _PhotoSourceSheet(
        title: '拍包装营养表',
        description: '拍下包装上的「营养成分表」，会换算成每 100g 热量、蛋白质、脂肪、碳水和钠，并填入默认份量；保存前请核对。',
      ),
    );
    if (source == null || !mounted) return;
    setState(() => _readingLabel = true);
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 90,
      );
      if (file == null) {
        if (mounted) setState(() => _readingLabel = false);
        return;
      }
      final config = await ref.read(aiConfigProvider.future);
      final estimate = await ref
          .read(aiServiceProvider)
          .analyzeNutritionLabel(path: file.path, config: config);
      if (!mounted) return;
      final category = estimate.category;
      _applySuggestion(
        FoodSuggestion(
          name: estimate.name,
          category: category != null && _customCategories.contains(category)
              ? category
              : '零食',
          caloriesPer100g: estimate.caloriesPer100g,
          proteinPer100g: estimate.proteinPer100g,
          fatPer100g: estimate.fatPer100g,
          carbsPer100g: estimate.carbsPer100g,
          sodiumPer100g: estimate.sodiumPer100g,
          defaultPortionGrams: estimate.grams,
          portionLabel: estimate.portionLabel ?? '1 份',
          units: estimate.units,
          fromLibrary: false,
          source: 'ai',
          local: estimate.local,
          fallbackFromCloud: estimate.fallbackFromCloud,
        ),
      );
      setState(() => _readingLabel = false);
      showAppSnack(
        context,
        estimate.fallbackFromCloud
            ? '云端 API 不可用或未配置，已自动用本地模型识别营养表并换算为每 100g，请核对后保存'
            : estimate.local
            ? '已用本地模型识别营养表并换算为每 100g，请核对后保存'
            : '已识别营养表并换算为每 100g，请核对后保存',
      );
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() => _readingLabel = false);
      showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _readingLabel = false);
      showAppSnack(context, '识别营养表失败：$e', error: true);
    }
  }

  void _applySuggestion(FoodSuggestion suggestion) {
    setState(() {
      _name.text = suggestion.name;
      _category = suggestion.category;
      _calories.text = _number(suggestion.caloriesPer100g);
      _protein.text = _number(suggestion.proteinPer100g);
      _fat.text = _number(suggestion.fatPer100g);
      _carbs.text = _number(suggestion.carbsPer100g);
      _sodium.text = _number(suggestion.sodiumPer100g);
      _portionGrams.text = _number(suggestion.defaultPortionGrams);
      _portionLabel.text = suggestion.portionLabel;
      for (final draft in _units) {
        draft.dispose();
      }
      _units.clear();
      for (final unit in suggestion.units.take(6)) {
        final draft = _UnitDraft();
        draft.label.text = unit.label;
        draft.grams.text = formatEditableNumber(unit.grams);
        _units.add(draft);
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final calories = _value(_calories);
    final protein = _value(_protein);
    final fat = _value(_fat);
    final carbs = _value(_carbs);
    final sodium = _value(_sodium);
    final units = <FoodUnit>[];
    final unitLabels = <String>{};
    for (final draft in _units) {
      final label = draft.label.text.trim();
      final gramsText = draft.grams.text.trim();
      if (label.isEmpty && gramsText.isEmpty) continue;
      final grams = double.tryParse(gramsText);
      if (label.isEmpty) {
        showAppSnack(context, '给单位起个名字，例如「个」', error: true);
        return;
      }
      if (grams == null || grams < 0.1 || grams > 3000) {
        showAppSnack(context, '「$label」的克数请在 0.1–3000g 之间', error: true);
        return;
      }
      if (!unitLabels.add(label)) {
        showAppSnack(context, '单位「$label」重复了', error: true);
        return;
      }
      units.add(FoodUnit(label: label, grams: grams));
    }

    var portion = _value(_portionGrams);
    var label = _portionLabel.text.trim().isEmpty
        ? '1 份'
        : _portionLabel.text.trim();
    // The first unit becomes the default serving when the user left the
    // defaults untouched; otherwise respect the explicit portion fields.
    if (units.isNotEmpty &&
        _portionGrams.text.trim() == '100' &&
        label == '1 份') {
      portion = units.first.grams;
      label = '1${units.first.label}';
    }

    if (name.isEmpty) {
      showAppSnack(context, '给食物起个名字', error: true);
      return;
    }
    if (calories < 0 || protein < 0 || fat < 0 || carbs < 0 || sodium < 0) {
      showAppSnack(context, '营养值不能是负数', error: true);
      return;
    }
    if (calories == 0 && !_allowsZeroCalories) {
      showAppSnack(context, '每 100g 热量不能为 0', error: true);
      return;
    }
    if (portion <= 0 || portion > 3000) {
      showAppSnack(context, '默认份量请在 1–3000g 之间', error: true);
      return;
    }

    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final existing = widget.existing;
    try {
      final result = await ref
          .read(foodRepositoryProvider)
          .saveCustomFood(
            existing: existing,
            barcode: widget.barcode,
            name: name,
            category: _category,
            caloriesPer100g: calories,
            proteinPer100g: protein,
            fatPer100g: fat,
            carbsPer100g: carbs,
            sodiumPer100g: sodium,
            defaultPortionGrams: portion,
            portionLabel: label,
            unitsJson: encodeFoodUnits(units),
          );
      if (!mounted) return;
      if (result.duplicate != null) {
        if (!mounted) return;
        setState(() => _saving = false);
        showAppSnack(context, '已有同名食物「$name」，换个名字或直接编辑已有食物', error: true);
        return;
      }
      final saved = result.food!;
      ref.invalidate(foodsProvider);
      ref.invalidate(foodHistoryProvider);
      if (!mounted) return;
      Navigator.of(context).pop(saved);
      messenger.showSnackBar(
        SnackBar(
          content: Text(result.created ? '已创建自定义食物：$name' : '已更新自定义食物：$name'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '保存失败：$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final editing = widget.existing != null;
    final categories = _customCategories.contains(_category)
        ? _customCategories
        : [_category, ..._customCategories];
    return AppDetailScaffold(
      title: editing ? '编辑食物' : '自定义食物',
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
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _name,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          hintText: '例如：妈妈做的番茄炒蛋',
                        ),
                      ),
                    ),
                    SizedBox(width: t.space.sm),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: PillButton(
                        label: '联网搜索',
                        icon: Icons.public_rounded,
                        style: PillButtonStyle.secondary,
                        onPressed: _onlineFill,
                      ),
                    ),
                  ],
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
                    for (final category in categories)
                      DropdownMenuItem(value: category, child: Text(category)),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _category = value);
                    }
                  },
                ),
              ),
              SizedBox(height: t.space.md),
              Row(
                children: [
                  Expanded(
                    child: PillButton(
                      label: 'AI 一键填写',
                      icon: Icons.auto_awesome_rounded,
                      style: PillButtonStyle.secondary,
                      expand: true,
                      loading: _estimating,
                      onPressed: _estimating || _recognizing || _readingLabel
                          ? null
                          : _estimate,
                    ),
                  ),
                  SizedBox(width: t.space.sm),
                  Expanded(
                    child: PillButton(
                      label: '拍照添加',
                      icon: Icons.photo_camera_rounded,
                      style: PillButtonStyle.secondary,
                      expand: true,
                      loading: _recognizing,
                      onPressed: _estimating || _recognizing || _readingLabel
                          ? null
                          : _addFromPhoto,
                    ),
                  ),
                ],
              ),
              SizedBox(height: t.space.sm),
              PillButton(
                label: '拍包装营养表',
                icon: Icons.receipt_long_rounded,
                style: PillButtonStyle.secondary,
                expand: true,
                loading: _readingLabel,
                onPressed: _estimating || _recognizing || _readingLabel
                    ? null
                    : _addFromLabel,
              ),
              SizedBox(height: t.space.xs),
              Text(
                '输入菜名点「AI 一键填写」，会先查本地食物库，找不到再让 AI 或已下载的本地模型估算营养、默认份量和份量单位；也可以拍照识别，或拍包装营养表自动换算每 100g。填入后都能手动修改。',
                style: t.text.caption,
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.gap),
        AppSectionTitle(
          title: '每 100g 营养',
          subtitle: widget.existing != null
              ? '营养来源：${foodSourceInfo(widget.existing!.source).label} · '
                    '${foodSourceInfo(widget.existing!.source).description}'
              : '保存后营养来源记为「自定义」',
        ),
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
        SizedBox(height: t.space.gap),
        const AppSectionTitle(title: '份量单位（可选）'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '例如「个」= 50g。记录时可在克和单位之间切换，第一个单位会作为默认份量。',
                style: t.text.caption,
              ),
              for (var i = 0; i < _units.length; i++) ...[
                SizedBox(height: t.space.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 2,
                      child: _labeledField(
                        label: '单位',
                        child: TextField(
                          controller: _units[i].label,
                          decoration: const InputDecoration(hintText: '个'),
                        ),
                      ),
                    ),
                    SizedBox(width: t.space.sm),
                    Expanded(
                      flex: 3,
                      child: _labeledField(
                        label: '每单位克数',
                        child: TextField(
                          controller: _units[i].grams,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: const [
                            DecimalTextInputFormatter(maxIntegerDigits: 4),
                          ],
                          decoration: const InputDecoration(suffixText: 'g'),
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.only(top: t.space.lg),
                      child: IconButton(
                        tooltip: '删除单位',
                        onPressed: () => _removeUnit(i),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              SizedBox(height: t.space.sm),
              TextButton.icon(
                onPressed: _addUnit,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('添加单位'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _addUnit() {
    if (_units.length >= 6) {
      showAppSnack(context, '最多添加 6 个单位', error: true);
      return;
    }
    setState(() => _units.add(_UnitDraft()));
  }

  void _removeUnit(int index) {
    setState(() {
      _units.removeAt(index).dispose();
    });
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
        inputFormatters: const [DecimalTextInputFormatter(maxIntegerDigits: 6)],
        decoration: InputDecoration(suffixText: suffix),
      ),
    );
  }
}

class _PhotoSourceSheet extends StatelessWidget {
  const _PhotoSourceSheet({
    this.title = '拍照添加食物',
    this.description = '拍下食物或包装，AI 会填入名称、营养、默认份量和单位，保存后加入食物库，不会记入某一餐。',
  });

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: t.text.section),
        SizedBox(height: t.space.xxs),
        Text(description, style: t.text.caption),
        SizedBox(height: t.space.lg),
        Row(
          children: [
            Expanded(
              child: PillButton(
                label: '拍照',
                icon: Icons.photo_camera_rounded,
                style: PillButtonStyle.primary,
                expand: true,
                onPressed: () => Navigator.pop(context, ImageSource.camera),
              ),
            ),
            SizedBox(width: t.space.md),
            Expanded(
              child: PillButton(
                label: '从相册选择',
                icon: Icons.photo_library_rounded,
                style: PillButtonStyle.secondary,
                expand: true,
                onPressed: () => Navigator.pop(context, ImageSource.gallery),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
