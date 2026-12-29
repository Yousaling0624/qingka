import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/app_database.dart';
import '../../../core/models/recognition_progress.dart';
import '../../../core/providers.dart';
import '../../../core/repositories/food_repository.dart';
import '../../../core/services/food_name_matcher.dart';
import '../../../core/services/online_food_search_service.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/number_format.dart';
import '../../../core/widgets/bento.dart';
import '../../../core/widgets/app_tag.dart';
import '../../../core/widgets/common.dart';

/// Searchable local food library picker modal sheet. Returns the chosen
/// [Food] row without side effects (caller binds or saves it).
Future<Food?> showFoodLibraryPicker(
  BuildContext context, {
  String initialQuery = '',
}) {
  return showAppSheet<Food>(
    context,
    _FoodLibraryPickerSheet(initialQuery: initialQuery),
  );
}

class _FoodLibraryPickerSheet extends ConsumerStatefulWidget {
  const _FoodLibraryPickerSheet({required this.initialQuery});

  final String initialQuery;

  @override
  ConsumerState<_FoodLibraryPickerSheet> createState() =>
      _FoodLibraryPickerSheetState();
}

class _FoodLibraryPickerSheetState
    extends ConsumerState<_FoodLibraryPickerSheet> {
  late final TextEditingController _search = TextEditingController(
    text: widget.initialQuery,
  );
  late Future<List<Food>> _future = _runSearch(widget.initialQuery);

  @override
  void initState() {
    super.initState();
  }

  Future<List<Food>> _runSearch(String query) async {
    final db = ref.read(databaseProvider);
    final q = query.trim().toLowerCase();
    final all = await db.getAllFoods();
    if (q.isEmpty) {
      final sorted = List<Food>.from(all)
        ..sort((a, b) {
          final ca = a.isCustom ? 0 : 1;
          final cb = b.isCustom ? 0 : 1;
          if (ca != cb) return ca.compareTo(cb);
          return a.name.compareTo(b.name);
        });
      return sorted.take(60).toList();
    }
    final matches = all.where((f) {
      return f.name.toLowerCase().contains(q) ||
          f.pinyin.toLowerCase().contains(q);
    }).toList();
    matches.sort((a, b) {
      final ap = a.name.toLowerCase().startsWith(q) ? 0 : 1;
      final bp = b.name.toLowerCase().startsWith(q) ? 0 : 1;
      if (ap != bp) return ap.compareTo(bp);
      if (a.isCustom != b.isCustom) return a.isCustom ? -1 : 1;
      return a.name.length.compareTo(b.name.length);
    });
    return matches.take(80).toList();
  }

  void _onChanged(String value) {
    setState(() {
      _future = _runSearch(value);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.all(t.space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('搜索食物库替换', style: t.text.section),
          SizedBox(height: t.space.xs),
          Text('匹配后将使用食物库的标准营养重新计算。', style: t.text.caption),
          SizedBox(height: t.space.md),
          TextField(
            controller: _search,
            autofocus: true,
            onChanged: _onChanged,
            decoration: InputDecoration(
              hintText: '输入菜名、品牌或拼音',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () {
                        _search.clear();
                        _onChanged('');
                      },
                    ),
            ),
          ),
          SizedBox(height: t.space.sm),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: FutureBuilder<List<Food>>(
              future: _future,
              builder: (context, snapshot) {
                final foods = snapshot.data;
                if (foods == null) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (foods.isEmpty) {
                  return Padding(
                    padding: EdgeInsets.symmetric(vertical: t.space.lg),
                    child: Text('没有找到匹配的食物，试试「联网搜索」。', style: t.text.body),
                  );
                }
                return ListView.separated(
                  shrinkWrap: true,
                  itemCount: foods.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: t.divider),
                  itemBuilder: (_, i) {
                    final food = foods[i];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(food.name, style: t.text.bodyStrong),
                      subtitle: Text(
                        '${formatNutrient(food.caloriesPer100g)} kcal/100g · ${food.category}',
                        style: t.text.caption,
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.pop(context, food),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Online nutrition search result picker. When the user taps a candidate it
/// pops with `(candidate, saveToLibrary)`. A reusable result list widget is
/// also exported for inline embedding (`CustomFoodScreen`).
Future<OnlineFoodCandidate?> showOnlineFoodSearch(
  BuildContext context, {
  required String initialQuery,
  void Function(RecognitionProgress)? onStage,
}) async {
  return showAppSheet<OnlineFoodCandidate>(
    context,
    OnlineFoodSearchSheet(initialQuery: initialQuery, onStage: onStage),
  );
}

class OnlineFoodSearchSheet extends ConsumerStatefulWidget {
  const OnlineFoodSearchSheet({
    super.key,
    required this.initialQuery,
    this.onStage,
    this.onPickCandidate,
    this.autoLoad = true,
  });

  final String initialQuery;

  /// Reports `searchingOnline` / `done` while searching (for recognition
  /// progress state machines that embed or open online search).
  final void Function(RecognitionProgress)? onStage;
  final void Function(
    OnlineFoodCandidate candidate, {
    required bool saveToLibrary,
  })?
  onPickCandidate;
  final bool autoLoad;

  @override
  ConsumerState<OnlineFoodSearchSheet> createState() =>
      OnlineFoodSearchSheetState();
}

class OnlineFoodSearchSheetState extends ConsumerState<OnlineFoodSearchSheet> {
  late final TextEditingController _query = TextEditingController(
    text: widget.initialQuery,
  );
  OnlineFoodSearchOutcome? _outcome;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.autoLoad && widget.initialQuery.trim().isNotEmpty) {
      Future<void>.microtask(_runSearch);
    }
  }

  Future<void> _runSearch() async {
    final q = _query.text.trim();
    if (q.isEmpty || _loading) return;
    setState(() => _loading = true);
    widget.onStage?.call(
      const RecognitionProgress(
        stage: RecognitionStage.searchingOnline,
        message: '正在联网查询真实营养数据',
      ),
    );
    final outcome = await ref.read(onlineFoodSearchServiceProvider).search(q);
    if (!mounted) return;
    widget.onStage?.call(
      const RecognitionProgress(stage: RecognitionStage.done),
    );
    setState(() {
      _loading = false;
      _outcome = outcome;
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final outcome = _outcome;
    return Padding(
      padding: EdgeInsets.all(t.space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('联网搜索营养', style: t.text.section),
          SizedBox(height: t.space.xs),
          Text(
            '优先查中国疾控预包装营养标签库，并同步查 Open Food Facts；结果按每 100g 展示。',
            style: t.text.caption,
          ),
          SizedBox(height: t.space.md),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _query,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _runSearch(),
                  decoration: const InputDecoration(
                    hintText: '输入食品或品牌名称',
                    prefixIcon: Icon(Icons.public_rounded, size: 20),
                  ),
                ),
              ),
              SizedBox(width: t.space.sm),
              PillButton(
                label: '搜索',
                style: PillButtonStyle.primary,
                loading: _loading,
                onPressed: _loading ? null : _runSearch,
              ),
            ],
          ),
          SizedBox(height: t.space.md),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (outcome != null && outcome.items.isEmpty) ...[
            InlineNotice(
              message:
                  outcome.errorMessage ??
                  '公开营养库没有找到「${_query.text.trim()}」，换个全称试试。',
              icon: Icons.info_outline_rounded,
              color: t.warningStrong,
            ),
          ] else if (outcome != null) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 380),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: outcome.items.length,
                separatorBuilder: (_, _) =>
                    Divider(height: 1, color: t.divider),
                itemBuilder: (_, i) {
                  final c = outcome.items[i];
                  return Padding(
                    padding: EdgeInsets.symmetric(vertical: t.space.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                c.displayName,
                                style: t.text.bodyStrong,
                              ),
                            ),
                            AppTag(
                              label: c.sourceLabel,
                              foreground: t.accentStrong,
                              background: t.accentSoft,
                            ),
                          ],
                        ),
                        SizedBox(height: t.space.xxs),
                        Text(
                          '每100g：${formatNutrient(c.caloriesPer100g)} kcal · '
                          '蛋白 ${formatNutrient(c.proteinPer100g)}g · '
                          '脂肪 ${formatNutrient(c.fatPer100g)}g · '
                          '碳水 ${formatNutrient(c.carbsPer100g)}g · '
                          '钠 ${formatNutrient(c.sodiumPer100g)}mg',
                          style: t.text.caption,
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () {
                                final callback = widget.onPickCandidate;
                                if (callback != null) {
                                  callback(c, saveToLibrary: false);
                                } else {
                                  Navigator.pop(context, c);
                                }
                              },
                              child: const Text('仅本次采纳'),
                            ),
                            if (widget.onPickCandidate != null)
                              TextButton(
                                onPressed: () {
                                  widget.onPickCandidate!(
                                    c,
                                    saveToLibrary: true,
                                  );
                                },
                                child: const Text('存入食物库'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Inline confirmation panel for strict-mode unmatched AI items:
/// status tag + Top-K library candidate chips + library search / online /
/// log-only actions.
class LibraryMatchPanel extends StatelessWidget {
  const LibraryMatchPanel({
    super.key,
    required this.candidates,
    required this.onBindFood,
    required this.onSearchLibrary,
    required this.onSearchOnline,
    required this.onLogOnly,
    this.logOnly = false,
    this.onlineBusy = false,
  });

  final List<FoodMatchCandidate> candidates;
  final ValueChanged<Food> onBindFood;
  final VoidCallback onSearchLibrary;
  final VoidCallback onSearchOnline;
  final VoidCallback onLogOnly;
  final bool logOnly;
  final bool onlineBusy;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(top: t.space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: AppTag(
                  label: logOnly ? '本次记录 · 不入库' : '待确认 · 请匹配食物库',
                  foreground: logOnly ? t.accentStrong : t.warningStrong,
                  background: logOnly ? t.accentSoft : t.warningSoft,
                ),
              ),
            ],
          ),
          if (candidates.isNotEmpty) ...[
            SizedBox(height: t.space.sm),
            Wrap(
              spacing: t.space.xs,
              runSpacing: t.space.xs,
              children: [
                for (final c in candidates.take(5))
                  ActionChip(
                    label: Text(
                      '${c.food.name} · ${formatNutrient(c.food.caloriesPer100g)}kcal',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    labelStyle: t.text.captionStrong.copyWith(
                      color: t.textPrimary,
                    ),
                    backgroundColor: t.accentSoft,
                    side: BorderSide.none,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(t.radii.small),
                    ),
                    onPressed: () => onBindFood(c.food),
                  ),
              ],
            ),
          ],
          SizedBox(height: t.space.sm),
          Wrap(
            spacing: t.space.xs,
            runSpacing: t.space.xs,
            children: [
              _ActionTextButton(
                icon: Icons.search_rounded,
                label: '搜索食物库',
                onTap: onSearchLibrary,
              ),
              _ActionTextButton(
                icon: Icons.public_rounded,
                label: onlineBusy ? '查询中…' : '联网搜索营养',
                onTap: onlineBusy ? null : onSearchOnline,
              ),
              if (!logOnly)
                _ActionTextButton(
                  icon: Icons.bookmark_border_rounded,
                  label: '仅本次记录',
                  onTap: onLogOnly,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionTextButton extends StatelessWidget {
  const _ActionTextButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return TextButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 15),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: t.accentStrong,
        backgroundColor: t.cardMuted,
        padding: EdgeInsets.symmetric(
          horizontal: t.space.sm,
          vertical: t.space.xs,
        ),
        minimumSize: const Size(0, 32),
        textStyle: t.text.captionStrong,
      ),
    );
  }
}

/// Saves an online candidate (or custom values) into the user's custom food
/// library via [FoodRepository] and returns the saved [Food].
Future<Food> saveOnlineCandidateToLibrary(
  WidgetRef ref,
  OnlineFoodCandidate candidate,
) async {
  final result = await ref
      .read(foodRepositoryProvider)
      .saveCustomFood(
        name: candidate.displayName,
        category: candidate.category,
        caloriesPer100g: candidate.caloriesPer100g,
        proteinPer100g: candidate.proteinPer100g,
        fatPer100g: candidate.fatPer100g,
        carbsPer100g: candidate.carbsPer100g,
        sodiumPer100g: candidate.sodiumPer100g,
        defaultPortionGrams: candidate.defaultPortionGrams > 0
            ? candidate.defaultPortionGrams
            : 100,
        portionLabel: candidate.portionLabel.isNotEmpty
            ? candidate.portionLabel
            : '100 g',
        unitsJson: '[]',
      );
  if (result.food != null) return result.food!;
  return result.duplicate!;
}
