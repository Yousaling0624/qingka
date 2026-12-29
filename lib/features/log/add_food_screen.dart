import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/models/food_units.dart';
import '../../core/providers.dart';
import '../../core/repositories/meal_log_repository.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/food_history.dart';
import '../../core/utils/food_source.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/number_input_formatter.dart';
import '../../core/widgets/unit_grams_input.dart';

const _historyRecent = '最近';
const _historyFrequent = '常吃';

const _filters = [_historyRecent, _historyFrequent, ..._categories];

const _categories = [
  '全部',
  '主食',
  '肉蛋',
  '水产',
  '蔬菜',
  '水果',
  '豆奶',
  '菜品',
  '套餐',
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
  Timer? _searchDebounce;
  String _filter = '全部';

  static const _searchDebounceDuration = Duration(milliseconds: 180);

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(
      () => ref.read(foodSearchQueryProvider.notifier).set(''),
    );
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    setState(() {});
    _searchDebounce?.cancel();
    _searchDebounce = Timer(_searchDebounceDuration, () {
      if (!mounted) return;
      ref.read(foodSearchQueryProvider.notifier).set(value);
    });
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _search.clear();
    ref.read(foodSearchQueryProvider.notifier).set('');
    setState(() {});
  }

  bool get _isHistoryFilter =>
      _filter == _historyRecent || _filter == _historyFrequent;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final results = ref.watch(foodSearchResultsProvider);
    final query = _search.text.trim();
    final showHistory = _isHistoryFilter && query.isEmpty;
    // History loads a 60-day stream; only subscribe while the history filters
    // are selected instead of on every add-food visit.
    final historyAsync = _isHistoryFilter
        ? ref.watch(foodHistoryProvider)
        : null;
    return AppDetailScaffold(
      title: '添加食物',
      subtitle:
          '${formatDateCn(widget.day)} · ${mealTypeLabel(widget.mealType)}',
      onBack: () => context.pop(),
      actions: [
        AppIconButton(
          icon: Icons.qr_code_scanner_rounded,
          tooltip: '扫码添加',
          filled: true,
          onTap: _openScan,
        ),
        SizedBox(width: t.space.xs),
        AppIconButton(
          icon: Icons.camera_alt_rounded,
          tooltip: '拍照识别',
          filled: true,
          onTap: _openPhoto,
        ),
      ],
      bottomBar: Row(
        children: [
          Expanded(
            child: PillButton(
              label: '自定义食物',
              icon: Icons.add_rounded,
              style: PillButtonStyle.secondary,
              height: AppMetrics.primaryButtonHeight,
              expand: true,
              onPressed: () => context.push('/food/new'),
            ),
          ),
          SizedBox(width: t.space.md),
          Expanded(
            child: PillButton(
              label: '拍照识别',
              icon: Icons.camera_alt_rounded,
              style: PillButtonStyle.primary,
              expand: true,
              onPressed: _openPhoto,
            ),
          ),
        ],
      ),
      slivers: [
        SliverList(
          delegate: SliverChildListDelegate([
            AppCard(
              child: TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                onChanged: _onSearchChanged,
                decoration: InputDecoration(
                  hintText: '搜索食物、菜品或拼音',
                  prefixIcon: const Icon(Icons.search_rounded, size: 21),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          onPressed: _clearSearch,
                          icon: const Icon(Icons.close_rounded, size: 19),
                        ),
                ),
              ),
            ),
            SizedBox(height: t.space.sm),
            BentoCard(
              padding: EdgeInsets.all(t.space.md),
              onTap: _openDescribe,
              semanticLabel: '一句话记录',
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: t.accentSoft,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.auto_awesome_rounded,
                      size: 20,
                      color: t.accentStrong,
                    ),
                  ),
                  SizedBox(width: t.space.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                '一句话记录',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.text.bodyStrong,
                              ),
                            ),
                            SizedBox(width: t.space.xs),
                            AppTag(
                              label: 'AI',
                              foreground: t.accentStrong,
                              background: t.accentSoft,
                            ),
                          ],
                        ),
                        SizedBox(height: t.space.xxxs),
                        Text('说说吃了什么，自动拆成食物和份量', style: t.text.caption),
                      ],
                    ),
                  ),
                  SizedBox(width: t.space.xs),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: t.textTertiary,
                  ),
                ],
              ),
            ),
            SizedBox(height: t.space.gap),
            SizedBox(
              height: 36,
              child: ListView.separated(
                padding: EdgeInsets.zero,
                scrollDirection: Axis.horizontal,
                itemCount: _filters.length,
                separatorBuilder: (_, _) => SizedBox(width: t.space.sm),
                itemBuilder: (context, index) {
                  final filter = _filters[index];
                  return GlassPill(
                    label: filter,
                    selected: _filter == filter,
                    onTap: () => setState(() => _filter = filter),
                  );
                },
              ),
            ),
            SizedBox(height: t.space.gap),
          ]),
        ),
        if (showHistory)
          ..._buildHistorySlivers(historyAsync!)
        else
          ...results.when(
            loading: () => <Widget>[
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: t.space.xxl),
                  child: Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: t.accentStrong,
                    ),
                  ),
                ),
              ),
            ],
            error: (error, _) => <Widget>[
              SliverToBoxAdapter(
                child: AppCard(
                  child: Row(
                    children: [
                      Icon(Icons.error_outline_rounded, color: t.warningStrong),
                      SizedBox(width: t.space.sm),
                      Expanded(
                        child: Text(
                          '加载失败：$error',
                          style: t.text.caption.copyWith(
                            color: t.warningStrong,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            data: (foods) {
              List<Food> filtered;
              if (_isHistoryFilter) {
                final ids = _historyItems(historyAsync?.value)
                    .map((item) => item.food.id);
                final idSet = ids.toSet();
                filtered = foods
                    .where((food) => idSet.contains(food.id))
                    .toList();
              } else {
                filtered = _filter == '全部'
                    ? foods
                    : foods.where((food) => food.category == _filter).toList();
              }
              if (filtered.isEmpty) {
                return <Widget>[
                  SliverToBoxAdapter(
                    child: AppCard(
                      child: EmptyState(
                        icon: Icons.search_off_rounded,
                        title: '没有找到',
                        message: _isHistoryFilter
                            ? '在「$_filter」里没有匹配的食物，换个关键词或切回全部分类。'
                            : '换个关键词，或创建一个自定义食物。',
                      ),
                    ),
                  ),
                ];
              }
              // Lazy so large food libraries only build the visible rows. The
              // rows share card surfaces and round only at the list ends, which
              // keeps the grouped-card look without an eager Column.
              return <Widget>[
                SliverList.builder(
                  itemCount: filtered.length,
                  itemBuilder: (context, index) => _FoodRow(
                    food: filtered[index],
                    first: index == 0,
                    last: index == filtered.length - 1,
                    onTap: () => showPortionSheet(
                      context,
                      filtered[index],
                      widget.mealType,
                      widget.day,
                    ),
                    onQuickAdd: () => _quickAdd(filtered[index]),
                  ),
                ),
              ];
            },
          ),
      ],
    );
  }

  void _openPhoto() {
    final day = Uri.encodeComponent(widget.day.toIso8601String());
    context.push('/photo?meal=${widget.mealType}&day=$day');
  }

  void _openScan() {
    final day = Uri.encodeComponent(widget.day.toIso8601String());
    context.push('/scan?meal=${widget.mealType}&day=$day');
  }

  void _openDescribe() {
    final day = Uri.encodeComponent(widget.day.toIso8601String());
    context.push('/describe?meal=${widget.mealType}&day=$day');
  }

  List<FoodHistoryItem> _historyItems(FoodHistory? history) {
    if (history == null) return const [];
    return _filter == _historyRecent ? history.recent : history.frequent;
  }

  List<Widget> _buildHistorySlivers(AsyncValue<FoodHistory> historyAsync) {
    final t = context.tokens;
    if (historyAsync.isLoading && historyAsync.value == null) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: t.space.xxl),
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: t.accentStrong,
              ),
            ),
          ),
        ),
      ];
    }
    if (historyAsync.hasError) {
      return [
        SliverToBoxAdapter(
          child: AppCard(
            child: Row(
              children: [
                Icon(Icons.error_outline_rounded, color: t.warningStrong),
                SizedBox(width: t.space.sm),
                Expanded(
                  child: Text(
                    '加载失败：${historyAsync.error}',
                    style: t.text.caption.copyWith(color: t.warningStrong),
                  ),
                ),
              ],
            ),
          ),
        ),
      ];
    }
    final items = _historyItems(historyAsync.value);
    if (items.isEmpty) {
      final recent = _filter == _historyRecent;
      return [
        SliverToBoxAdapter(
          child: AppCard(
            child: EmptyState(
              icon: recent
                  ? Icons.history_rounded
                  : Icons.local_fire_department_outlined,
              title: recent ? '还没有最近记录' : '还没有常吃记录',
              message: '记录几餐后，记录过的食物会出现在这里，一键再记一次。',
            ),
          ),
        ),
      ];
    }
    return [
      SliverList.builder(
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          final entry = item.lastEntry;
          final portion = formatPortion(
            grams: entry.grams,
            unitLabel: entry.unitLabel,
            unitAmount: entry.unitAmount,
          );
          final subtitle =
              '上次 $portion · ${formatRelativeDay(item.lastEatenAt)}'
              '${_filter == _historyFrequent ? ' · 共 ${item.count} 次' : ''}';
          return _FoodRow(
            food: item.food,
            first: index == 0,
            last: index == items.length - 1,
            subtitleOverride: subtitle,
            quickAddTooltip: '再记一次 ${item.food.name}',
            onTap: () => showPortionSheet(
              context,
              item.food,
              widget.mealType,
              widget.day,
            ),
            onQuickAdd: () => _quickAddHistory(item),
          );
        },
      ),
    ];
  }

  /// History quick-add repeats the last logged portion snapshot (not the
  /// food's default) on the currently selected day and meal.
  Future<void> _quickAddHistory(FoodHistoryItem item) async {
    final repository = ref.read(mealLogRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    final entry = item.lastEntry;
    final portion = formatPortion(
      grams: entry.grams,
      unitLabel: entry.unitLabel,
      unitAmount: entry.unitAmount,
    );
    try {
      final id = await repository.repeatEntryOnDay(
        entry,
        day: widget.day,
        mealType: widget.mealType,
      );
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '已添加 ${entry.name} · $portion · '
            '${formatNutrient(entry.calories)} kcal',
          ),
          duration: const Duration(seconds: 4),
          persist: false,
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => repository.deleteEntry(id),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '添加失败：$e', error: true);
    }
  }

  /// Huawei-style "+" on a row: add the default portion immediately, with an
  /// undo action. Tapping the row still opens the editable portion sheet.
  Future<void> _quickAdd(Food food) async {
    final repository = ref.read(mealLogRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    final units = resolveFoodUnits(
      unitsJson: food.unitsJson,
      portionLabel: food.portionLabel,
      portionGrams: food.defaultPortionGrams,
    );
    final unit = preferredUnit(units, food.portionLabel);
    final amount = unit == null
        ? null
        : amountForPortion(portionGrams: food.defaultPortionGrams, unit: unit);
    final grams = food.defaultPortionGrams;
    final ratio = grams / 100;
    final calories = food.caloriesPer100g * ratio;
    try {
      final id = await repository.logFoodPortion(
        food: food,
        eatenAt: repository.eatenAtFor(widget.day, widget.mealType),
        mealType: widget.mealType,
        grams: grams,
        unit: unit,
        unitAmount: amount,
      );
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '已添加 ${food.name} · ${food.portionLabel} · '
            '${formatNutrient(calories)} kcal',
          ),
          duration: const Duration(seconds: 4),
          persist: false,
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => repository.deleteEntry(id),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '添加失败：$e', error: true);
    }
  }
}

class _FoodRow extends StatelessWidget {
  const _FoodRow({
    required this.food,
    required this.first,
    required this.last,
    required this.onTap,
    required this.onQuickAdd,
    this.subtitleOverride,
    this.quickAddTooltip,
  });

  final Food food;
  final bool first;
  final bool last;
  final VoidCallback onTap;
  final VoidCallback onQuickAdd;
  final String? subtitleOverride;
  final String? quickAddTooltip;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final categoryColor = _categoryColor(food.category, t);
    final radius = Radius.circular(t.radii.card);
    final units = resolveFoodUnits(
      unitsJson: food.unitsJson,
      portionLabel: food.portionLabel,
      portionGrams: food.defaultPortionGrams,
    );
    final unit = preferredUnit(units, food.portionLabel);
    final portionCalories =
        food.caloriesPer100g * food.defaultPortionGrams / 100;
    final portionText = unit == null
        ? '${formatNutrient(food.caloriesPer100g)} kcal/100g'
        : '${formatNutrient(portionCalories)} kcal/${food.portionLabel}';
    final detail = unit == null
        ? '$portionText · 蛋白 ${formatNutrient(food.proteinPer100g)}g'
        : '$portionText · 每100g ${formatNutrient(food.caloriesPer100g)} kcal';
    final source = foodSourceInfo(food.source);
    final subtitle = subtitleOverride != null
        ? '$subtitleOverride · ${source.shortLabel}'
        : '${food.category} · $detail · ${source.shortLabel}';
    return ClipRRect(
      borderRadius: BorderRadius.vertical(
        top: first ? radius : Radius.zero,
        bottom: last ? radius : Radius.zero,
      ),
      child: PressableScale(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: AppMetrics.settingRowHeight,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: t.space.card,
            vertical: t.space.sm,
          ),
          color: t.card,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: AppMetrics.iconTileSize,
                    height: AppMetrics.iconTileSize,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: t.trackOf(categoryColor),
                      borderRadius: BorderRadius.circular(t.radii.iconTile),
                    ),
                    child: Text(
                      food.name.isEmpty ? '?' : food.name.substring(0, 1),
                      style: t.text.cardTitle,
                    ),
                  ),
                  SizedBox(width: t.space.sm),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          food.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.text.bodyStrong,
                        ),
                        SizedBox(height: t.space.xxxs),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.text.caption,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: t.space.sm),
                  Tooltip(
                    message: quickAddTooltip ?? '快速添加 ${food.portionLabel}',
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: Material(
                        color: t.accentSoft,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: onQuickAdd,
                          child: Icon(
                            Icons.add_rounded,
                            size: 20,
                            color: t.accentStrong,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (!last) ...[
                SizedBox(height: t.space.sm),
                Divider(height: 0.5, thickness: 0.5, color: t.divider),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Color _categoryColor(String category, AppTokens t) => switch (category) {
    '主食' => t.carbs,
    '肉蛋' => t.warningStrong,
    '水产' => t.protein,
    '蔬菜' => t.accentStrong,
    '水果' => t.fat,
    '豆奶' => t.protein,
    '套餐' => t.accent,
    '汤粥' => t.accentStrong,
    _ => t.sodium,
  };
}

Future<void> showPortionSheet(
  BuildContext context,
  Food food,
  String mealType,
  DateTime day,
) async {
  await showAppSheet<void>(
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
  late final TextEditingController _amount;
  late final TextEditingController _unitGrams;
  late final List<FoodUnit> _units;
  final Map<String, String> _unitGramsTexts = {};
  FoodUnit? _unit;
  late String _meal;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final food = widget.food;
    _units = resolveFoodUnits(
      unitsJson: food.unitsJson,
      portionLabel: food.portionLabel,
      portionGrams: food.defaultPortionGrams,
    );
    for (final unit in _units) {
      _unitGramsTexts[unit.label] = formatEditableNumber(unit.grams);
    }
    _unit = preferredUnit(_units, food.portionLabel);
    _unitGrams = TextEditingController(
      text: _unit == null ? '' : formatEditableNumber(_unit!.grams),
    );
    final amount = _unit == null
        ? food.defaultPortionGrams
        : amountForPortion(portionGrams: food.defaultPortionGrams, unit: _unit);
    _amount = TextEditingController(text: formatEditableNumber(amount));
    _meal = widget.initialMeal;
  }

  @override
  void dispose() {
    _amount.dispose();
    _unitGrams.dispose();
    super.dispose();
  }

  double? get _amountValue => parseInputNumber(_amount.text);

  double? get _currentUnitGrams =>
      _unit == null ? null : parseInputNumber(_unitGrams.text);

  double? get _gramsValue {
    final amount = _amountValue;
    if (amount == null) return null;
    final unit = _unit;
    if (unit == null) return amount;
    final perUnit = _currentUnitGrams;
    if (perUnit == null || validateUnitGrams(perUnit) != null) return null;
    return amount * perUnit;
  }

  String? get _unitGramsError =>
      _unit == null ? null : validateUnitGrams(_currentUnitGrams);

  String? get _error => _unitGramsError ?? validatePortionGrams(_gramsValue);

  void _selectUnit(FoodUnit? unit) {
    final grams = _gramsValue;
    final previous = _unit;
    setState(() {
      if (previous != null) {
        _unitGramsTexts[previous.label] = _unitGrams.text;
      }
      _unit = unit;
      if (unit == null) {
        if (grams != null) _amount.text = formatEditableNumber(grams);
      } else {
        final saved = parseInputNumber(_unitGramsTexts[unit.label] ?? '');
        final perUnit = saved != null && validateUnitGrams(saved) == null
            ? saved
            : unit.grams;
        _unitGrams.text = formatEditableNumber(perUnit);
        if (grams != null && perUnit > 0) {
          _amount.text = formatEditableNumber(grams / perUnit);
        }
      }
    });
  }

  void _setGrams(double grams, {bool preferUnit = true}) {
    setState(() {
      final unit = preferUnit
          ? preferredUnit(_units, widget.food.portionLabel)
          : null;
      final previous = _unit;
      if (previous != null) {
        _unitGramsTexts[previous.label] = _unitGrams.text;
      }
      _unit = unit;
      if (unit != null) {
        final perUnit = unit.grams;
        _unitGrams.text = formatEditableNumber(perUnit);
        _unitGramsTexts[unit.label] = _unitGrams.text;
      }
      _amount.text = formatEditableNumber(
        unit == null ? grams : grams / unit.grams,
      );
    });
  }

  DateTime get _eatenAt =>
      ref.read(mealLogRepositoryProvider).eatenAtFor(widget.day, _meal);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final food = widget.food;
    final grams = _gramsValue;
    final validGrams = grams != null && validatePortionGrams(grams) == null;
    final ratio = validGrams ? grams / 100 : null;
    final unit = _unit;
    final defaultUnit = preferredUnit(_units, food.portionLabel);
    final source = foodSourceInfo(food.source);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(food.name, style: t.text.section),
        SizedBox(height: t.space.xxxs),
        Text(
          '${food.category} · 每 100g ${formatNutrient(food.caloriesPer100g)} kcal · '
          '营养来源：${source.label}',
          style: t.text.caption,
        ),
        SizedBox(height: t.space.xxxs),
        Text(source.description, style: t.text.caption),
        SizedBox(height: t.space.lg),
        Wrap(
          spacing: t.space.sm,
          runSpacing: t.space.sm,
          children: [
            for (final meal in const ['breakfast', 'lunch', 'dinner', 'snack'])
              GlassPill(
                label: mealTypeLabel(meal),
                selected: _meal == meal,
                onTap: () => setState(() => _meal = meal),
              ),
          ],
        ),
        SizedBox(height: t.space.md),
        Text('份量', style: t.text.captionStrong),
        SizedBox(height: t.space.xs),
        Wrap(
          spacing: t.space.sm,
          runSpacing: t.space.sm,
          children: [
            GlassPill(
              label: '克',
              selected: _unit == null,
              onTap: () => _selectUnit(null),
            ),
            for (final option in _units)
              GlassPill(
                label: option.label,
                selected: _unit == option,
                onTap: () => _selectUnit(option),
              ),
          ],
        ),
        SizedBox(height: t.space.xs),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: const [DecimalTextInputFormatter()],
          decoration: InputDecoration(
            labelText: '数量',
            suffixText: unit?.label ?? 'g',
            errorText: _amount.text.isEmpty || _unitGramsError != null
                ? null
                : _error,
            helperText: unit == null
                ? '默认 ${food.portionLabel} ≈ '
                      '${formatGrams(food.defaultPortionGrams)}'
                : null,
            helperMaxLines: 2,
          ),
          onChanged: (_) => setState(() {}),
        ),
        if (unit != null) ...[
          SizedBox(height: t.space.xs),
          UnitGramsInput(
            unitLabel: unit.label,
            controller: _unitGrams,
            errorText: _unitGramsError,
            onChanged: (_) => setState(() {}),
          ),
        ],
        if (unit != null && validGrams)
          Padding(
            padding: EdgeInsets.only(top: t.space.xxs),
            child: Text(
              '≈ ${formatGrams(grams)}',
              style: t.text.caption.copyWith(color: t.textSecondary),
            ),
          ),
        SizedBox(height: t.space.sm),
        Wrap(
          spacing: t.space.sm,
          runSpacing: t.space.sm,
          children: [
            GlassPill(
              label: '一份 ${food.portionLabel}',
              onTap: () => _setGrams(food.defaultPortionGrams),
            ),
            GlassPill(
              label: '半份',
              onTap: () => _setGrams(food.defaultPortionGrams / 2),
            ),
            GlassPill(
              label: '100g',
              onTap: () => _setGrams(100, preferUnit: false),
            ),
            if (defaultUnit != null && unit != defaultUnit)
              GlassPill(
                label: '1${defaultUnit.label}',
                onTap: () => _setGrams(defaultUnit.grams),
              ),
          ],
        ),
        SizedBox(height: t.space.lg),
        Container(
          padding: EdgeInsets.all(t.space.md),
          decoration: BoxDecoration(
            color: t.cardMuted,
            borderRadius: BorderRadius.circular(t.radii.small),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: StatColumn(
                      label: '热量',
                      value: ratio == null
                          ? '—'
                          : formatNutrient(food.caloriesPer100g * ratio),
                      unit: 'kcal',
                      color: t.accentStrong,
                    ),
                  ),
                  Expanded(
                    child: StatColumn(
                      label: '蛋白',
                      value: ratio == null
                          ? '—'
                          : formatNutrient(food.proteinPer100g * ratio),
                      unit: 'g',
                      color: t.protein,
                    ),
                  ),
                  Expanded(
                    child: StatColumn(
                      label: '脂肪',
                      value: ratio == null
                          ? '—'
                          : formatNutrient(food.fatPer100g * ratio),
                      unit: 'g',
                      color: t.fat,
                    ),
                  ),
                  Expanded(
                    child: StatColumn(
                      label: '碳水',
                      value: ratio == null
                          ? '—'
                          : formatNutrient(food.carbsPer100g * ratio),
                      unit: 'g',
                      color: t.carbs,
                    ),
                  ),
                ],
              ),
              SizedBox(height: t.space.sm),
              Divider(height: 1, color: t.divider),
              SizedBox(height: t.space.xs),
              Text(
                ratio == null
                    ? '钠 —'
                    : '钠 ${formatNutrient(food.sodiumPer100g * ratio)} mg',
                style: t.text.caption,
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.lg),
        SizedBox(
          width: double.infinity,
          child: PillButton(
            label: '添加到${mealTypeLabel(_meal)}',
            icon: Icons.add_rounded,
            style: PillButtonStyle.primary,
            expand: true,
            loading: _saving,
            onPressed: _saving || _error != null ? null : _save,
          ),
        ),
      ],
    );
  }

  Future<void> _save() async {
    final grams = _gramsValue;
    final error = validatePortionGrams(grams);
    if (error != null) {
      showAppSnack(context, error, error: true);
      return;
    }
    final amount = _amountValue;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final food = widget.food;
      final ratio = grams! / 100;
      final calories = food.caloriesPer100g * ratio;
      final unit = _unit;
      final perUnit = _currentUnitGrams;
      await ref
          .read(mealLogRepositoryProvider)
          .logFoodPortion(
            food: food,
            eatenAt: _eatenAt,
            mealType: _meal,
            grams: grams,
            unit: unit == null || perUnit == null
                ? unit
                : FoodUnit(label: unit.label, grams: perUnit),
            unitAmount: amount,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '已添加 ${food.name} · '
            '${formatPortion(grams: grams, unitLabel: unit?.label ?? '', unitAmount: amount)}'
            ' · ${formatNutrient(calories)} kcal',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '添加失败：$e', error: true);
    }
  }
}
