import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/models/local_model.dart';
import '../../core/models/recognition_progress.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/repositories/meal_log_repository.dart';
import '../../core/services/ai_service.dart';
import '../../core/services/food_library_service.dart';
import '../../core/services/food_name_matcher.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/recognition_progress_view.dart';
import 'widgets/ai_item_edit_sheet.dart';
import 'widgets/library_match_panel.dart';

part 'widgets/describe_log_widgets.dart';

/// One user sentence in the conversation and the assistant's response.
class _Turn {
  _Turn({required this.userText});

  final String userText;
  bool loading = true;
  String? reply;
  String? note;
  String? summary;
  String? error;
  RecognitionProgress? progress;
}

class DescribeLogScreen extends ConsumerStatefulWidget {
  const DescribeLogScreen({
    super.key,
    required this.mealType,
    required this.day,
  });

  final String mealType;
  final DateTime day;

  @override
  ConsumerState<DescribeLogScreen> createState() => _DescribeLogScreenState();
}

class _DescribeLogScreenState extends ConsumerState<DescribeLogScreen> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final List<_Turn> _turns = [];
  List<AiFoodItem> _items = [];
  late String _meal;
  bool _loading = false;
  bool _saving = false;
  bool _mock = false;
  bool _local = false;
  bool _fallback = false;
  bool _strictActive = false;
  bool _onlineBusy = false;
  List<List<FoodMatchCandidate>> _candidates = [];

  @override
  void initState() {
    super.initState();
    _meal = widget.mealType;
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Used by builders in the part file; extensions cannot call the protected
  /// [setState] directly.
  void rebuild(VoidCallback fn) => setState(fn);

  double get _totalCalories =>
      _items.fold(0.0, (sum, item) => sum + item.calories);

  bool get _canSend => !_loading && !_saving && _input.text.trim().isNotEmpty;

  DateTime get _eatenAt =>
      ref.read(mealLogRepositoryProvider).eatenAtFor(widget.day, _meal);

  static double _sumCalories(Iterable<AiFoodItem> items) =>
      items.fold(0.0, (sum, item) => sum + item.calories);

  static String _defaultReply(List<AiFoodItem> items) => items.isEmpty
      ? '没有识别到可以记录的食物，可以换个说法再试一次。'
      : '好的，清单已更新为 ${items.length} 项。';

  Future<void> _send() async {
    if (!_canSend) return;
    final text = _input.text.trim();
    _input.clear();
    final turn = _Turn(userText: text);
    rebuild(() {
      _turns.add(turn);
      _focus.unfocus();
    });
    await _run(turn);
  }

  Future<void> _retry(_Turn turn) async {
    if (_loading || _saving) return;
    await _run(turn);
  }

  Future<void> _run(_Turn turn) async {
    rebuild(() {
      _loading = true;
      turn.loading = true;
      turn.error = null;
      turn.progress = const RecognitionProgress(
        stage: RecognitionStage.analyzingText,
      );
    });
    try {
      final config = await ref.read(aiConfigProvider.future);
      final result = await ref
          .read(describeLogServiceProvider)
          .parse(
            message: turn.userText,
            draft: List.of(_items),
            config: config,
            onProgress: (p) {
              if (!mounted || !turn.loading) return;
              rebuild(() => turn.progress = p);
            },
          );
      if (!mounted) return;
      final strict =
          (config.effectiveStrictLibraryMatch ||
              result.local ||
              result.fallbackFromCloud) &&
          !result.mock;
      final nextCandidates = <List<FoodMatchCandidate>>[];
      if (strict) {
        final db = ref.read(databaseProvider);
        for (final item in result.items) {
          nextCandidates.add(
            item.fromLibrary
                ? const <FoodMatchCandidate>[]
                : await FoodNameMatcher.matchTopK(db, item.name),
          );
        }
      }
      if (!mounted) return;
      rebuild(() {
        _items = List.of(result.items);
        _candidates = nextCandidates.isEmpty
            ? [for (final _ in result.items) <FoodMatchCandidate>[]]
            : nextCandidates;
        _strictActive = strict;
        if (result.mealType != null) _meal = result.mealType!;
        _mock = result.mock;
        _local = result.local;
        _fallback = result.fallbackFromCloud;
        turn.loading = false;
        turn.progress = const RecognitionProgress(stage: RecognitionStage.done);
        turn.reply = result.reply ?? _defaultReply(result.items);
        turn.note = result.note;
        turn.summary = result.items.isEmpty
            ? null
            : '待记录 ${result.items.length} 项 · '
                  '${formatNutrient(_sumCalories(result.items))} kcal';
        _loading = false;
      });
    } on AiException catch (e) {
      if (!mounted) return;
      rebuild(() {
        turn.loading = false;
        turn.error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      rebuild(() {
        turn.loading = false;
        turn.error = '解析失败：$e';
        _loading = false;
      });
    }
  }

  void _reset() {
    if (_loading || _saving) return;
    rebuild(() {
      _turns.clear();
      _items = [];
      _mock = false;
      _local = false;
      _fallback = false;
      _strictActive = false;
      _candidates = [];
      _input.clear();
    });
  }

  void _fillExample(String text) {
    _input.text = text;
    _input.selection = TextSelection.collapsed(offset: text.length);
    _focus.requestFocus();
    rebuild(() {});
  }

  void _openManual() {
    final day = Uri.encodeComponent(widget.day.toIso8601String());
    context.push('/add-food?meal=$_meal&day=$day');
  }

  Future<void> _editItem(int index) async {
    final item = _items[index];
    final edited = await showAppSheet<AiFoodItem>(
      context,
      AiItemEditSheet(
        item: item,
        title: '修改食物',
        subtitle: '可以改名称、份量和营养；改完菜名可重新估算。',
      ),
    );
    if (edited == null || !mounted) return;
    List<FoodMatchCandidate> nextCandidates = const [];
    if (!edited.fromLibrary && _strictActive) {
      nextCandidates = await FoodNameMatcher.matchTopK(
        ref.read(databaseProvider),
        edited.name,
      );
    }
    if (!mounted) return;
    setState(() {
      _items[index] = edited;
      _ensureCandidateSlots();
      _candidates[index] = nextCandidates;
    });
  }

  void _ensureCandidateSlots() {
    while (_candidates.length < _items.length) {
      _candidates.add(const []);
    }
  }

  void _bindCandidateFood(int index, Food food) {
    setState(() {
      _items[index] = FoodLibraryService.bindFood(food, _items[index]);
      if (index < _candidates.length) _candidates[index] = const [];
    });
  }

  Future<void> _searchLibraryForItem(int index) async {
    final food = await showFoodLibraryPicker(
      context,
      initialQuery: _items[index].name,
    );
    if (food == null || !mounted) return;
    _bindCandidateFood(index, food);
  }

  Future<void> _searchOnlineForItem(int index) async {
    if (_onlineBusy) return;
    setState(() => _onlineBusy = true);
    try {
      final candidate = await showOnlineFoodSearch(
        context,
        initialQuery: _items[index].name,
      );
      if (candidate == null || !mounted) return;
      final saveToLibrary = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('采纳联网营养'),
          content: Text(
            '已查到「${candidate.displayName}」（${formatNutrient(candidate.caloriesPer100g)} kcal/100g）。是否同时保存为我的自定义食物？',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('仅本次记录'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('存入食物库'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (saveToLibrary == true) {
        final saved = await saveOnlineCandidateToLibrary(ref, candidate);
        if (!mounted) return;
        _bindCandidateFood(index, saved);
        ref.invalidate(foodsProvider);
      } else {
        setState(() {
          _items[index] = candidate.toAiFoodItem(_items[index].grams);
          if (index < _candidates.length) _candidates[index] = const [];
        });
      }
    } finally {
      if (mounted) setState(() => _onlineBusy = false);
    }
  }

  Future<bool> _confirmUnmatchedBeforeSave() async {
    final count = _items.where((i) => i.isLibraryUnconfirmed).length;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('还有 $count 项未匹配食物库'),
        content: const Text(
          '为避免 AI 估算污染食物库，建议先点候选芯片、「搜索食物库」或「联网搜索营养」确认营养；也可以全部仅记入本次饮食（不写入食物库）。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('去匹配 / 联网确认'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'logOnly'),
            child: const Text('全部仅本次记录'),
          ),
        ],
      ),
    );
    if (action != 'logOnly') return false;
    setState(() {
      for (var i = 0; i < _items.length; i++) {
        if (_items[i].isLibraryUnconfirmed) {
          _items[i] = _items[i].copyWith(logOnly: true);
        }
      }
    });
    return true;
  }

  void _removeItem(int index) {
    setState(() {
      _items.removeAt(index);
      if (index < _candidates.length) _candidates.removeAt(index);
    });
  }

  Future<void> _editGrams(int index) async {
    final item = _items[index];
    final value = await showDialog<double>(
      context: context,
      builder: (_) => PortionGramsDialog(
        title: '修改 ${item.name} 的份量',
        initial: formatEditableNumber(item.grams),
      ),
    );
    if (value == null || value <= 0 || value > 3000) return;
    setState(() => _items[index] = item.scaledTo(value));
  }

  Future<void> _save() async {
    if (_items.isEmpty || _saving) return;
    if (_strictActive && _items.any((item) => item.isLibraryUnconfirmed)) {
      final confirmed = await _confirmUnmatchedBeforeSave();
      if (!confirmed || !mounted) return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final library = ref.read(foodLibraryServiceProvider);
      final isMock = _mock;
      final eatenAt = _eatenAt;
      final count = _items.length;
      final calories = _totalCalories;
      await ref
          .read(mealLogRepositoryProvider)
          .recordDescribedItems(
            items: _items,
            eatenAt: eatenAt,
            mealType: _meal,
            mock: isMock,
            library: library,
          );
      if (mounted && !isMock) ref.invalidate(foodsProvider);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '已记入${mealTypeLabel(_meal)} · $count 项 · '
            '${formatNutrient(calories)} kcal',
          ),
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
    return AppDetailScaffold(
      title: '一句话记录',
      subtitle: '说说吃了什么，确认后记入',
      onBack: () => context.pop(),
      actions: [
        if (_turns.isNotEmpty)
          TextButton(
            onPressed: _loading || _saving ? null : _reset,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: EdgeInsets.symmetric(horizontal: t.space.xs),
            ),
            child: const Text('重来'),
          ),
      ],
      bottomBar: _buildBottomBar(),
      children: _buildBody(),
    );
  }
}
