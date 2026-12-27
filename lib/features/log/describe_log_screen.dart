import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/local_model.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/repositories/meal_log_repository.dart';
import '../../core/services/ai_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import 'widgets/ai_item_edit_sheet.dart';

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
    });
    try {
      final config = await ref.read(aiConfigProvider.future);
      final result = await ref
          .read(describeLogServiceProvider)
          .parse(
            message: turn.userText,
            draft: List.of(_items),
            config: config,
          );
      if (!mounted) return;
      rebuild(() {
        _items = List.of(result.items);
        if (result.mealType != null) _meal = result.mealType!;
        _mock = result.mock;
        _local = result.local;
        _fallback = result.fallbackFromCloud;
        turn.loading = false;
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
    setState(() => _items[index] = edited);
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
