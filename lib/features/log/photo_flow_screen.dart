import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../core/models/local_model.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/services/ai_service.dart';
import '../../core/services/meal_combo_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/food_source.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import 'widgets/ai_item_edit_sheet.dart';

part 'widgets/photo_flow_sections.dart';

part 'widgets/photo_flow_widgets.dart';

class PhotoFlowScreen extends ConsumerStatefulWidget {
  const PhotoFlowScreen({
    super.key,
    required this.mealType,
    required this.day,
    this.initialSource,
  });

  final String mealType;
  final DateTime day;

  /// `camera` or `gallery`; when set the picker opens automatically once.
  final String? initialSource;

  @override
  ConsumerState<PhotoFlowScreen> createState() => _PhotoFlowScreenState();
}

class _PhotoFlowScreenState extends ConsumerState<PhotoFlowScreen> {
  /// Used by section builders in part files; extensions cannot call
  /// the protected [setState] directly.
  void rebuild(VoidCallback fn) => setState(fn);
  final _picker = ImagePicker();
  late String _meal;
  String? _imagePath;
  AiFoodResult? _result;
  List<AiFoodItem> _items = [];
  String? _error;
  bool _loading = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _meal = widget.mealType;
    final source = widget.initialSource;
    if (source != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _pick(source == 'gallery' ? ImageSource.gallery : ImageSource.camera);
      });
    }
  }

  double get _totalCalories =>
      _items.fold(0.0, (sum, item) => sum + item.calories);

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

  Future<void> _pick(ImageSource source) async {
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 82,
      );
      if (file == null) return;
      setState(() {
        _imagePath = file.path;
        _result = null;
        _items = [];
        _error = null;
      });
      await _analyze();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '无法打开相机或相册：$e');
    }
  }

  Future<void> _analyze() async {
    final path = _imagePath;
    if (path == null || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final config = await ref.read(aiConfigProvider.future);
      final result = await ref
          .read(aiServiceProvider)
          .analyzeImage(path: path, config: config);
      if (!mounted) return;
      // Crop each dish out of the shared photo so log rows can show the dish
      // itself instead of the same full plate on every entry.
      var items = result.items;
      if (!result.mock) {
        try {
          items = await ref
              .read(photoCropServiceProvider)
              .attachCrops(sourcePath: path, items: result.items);
        } catch (_) {
          // Thumbnail cropping is cosmetic; never fail the recognition for it.
        }
      }
      // Models still tend to split a rice bowl into protein + rice + sides.
      // Fold those groups back into one whole-meal record; the card keeps the
      // original items expandable and can split them again on demand.
      items = const MealComboService().mergeRecognized(items);
      if (!mounted) return;
      setState(() {
        _result = result;
        _items = List.of(items);
        _loading = false;
      });
      if (!result.mock) {
        // Recognized dishes become searchable/recordable next time. This is
        // best-effort and must not turn a successful recognition into an error.
        await ref.read(foodLibraryServiceProvider).ensureFoods(items);
        if (mounted) ref.invalidate(foodsProvider);
      }
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '识别失败：$e';
        _loading = false;
      });
    }
  }

  void _demo() {
    final result = ref.read(aiServiceProvider).mockResult();
    final items = const MealComboService().mergeRecognized(result.items);
    setState(() {
      _result = result;
      _items = List.of(items);
      _imagePath = null;
      _error = null;
    });
  }

  void _reset() {
    setState(() {
      _result = null;
      _items = [];
      _error = null;
      _imagePath = null;
    });
  }

  Future<void> _save() async {
    if (_items.isEmpty || _saving) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final db = ref.read(databaseProvider);
      final library = ref.read(foodLibraryServiceProvider);
      final isMock = _result?.mock ?? false;
      final eatenAt = _eatenAt;
      // One transaction for the whole batch: a failure while saving item N
      // must not leave items 1..N-1 behind as half a meal.
      await db.transaction(() async {
        for (final item in _items) {
          String? foodId;
          try {
            foodId = isMock
                ? (await db.findFoodByName(item.name))?.id
                : await library.ensureFood(item);
          } catch (_) {
            // A failed library write must not block recording the meal.
          }
          await db.addMealEntry(
            MealEntriesCompanion.insert(
              id: const Uuid().v4(),
              eatenAt: eatenAt,
              mealType: _meal,
              foodId: Value(foodId),
              name: item.name,
              grams: item.grams,
              calories: item.calories,
              proteinG: item.proteinG,
              fatG: item.fatG,
              carbsG: item.carbsG,
              sodiumMg: item.sodiumMg,
              photoPath: Value(item.photoPath ?? _imagePath),
              aiConfidence: Value(item.confidence),
            ),
          );
        }
      });
      if (mounted && !isMock) ref.invalidate(foodsProvider);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '已保存 ${_items.length} 项 · '
            '${formatNutrient(_totalCalories)} kcal',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '保存失败：$e', error: true);
    }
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

  Future<void> _editItem(int index) async {
    final item = _items[index];
    final edited = await showAppSheet<AiFoodItem>(
      context,
      AiItemEditSheet(item: item),
    );
    if (edited == null) return;
    setState(() => _items[index] = edited);
  }

  void _splitItem(int index) {
    final item = _items[index];
    if (item.components.isEmpty) return;
    setState(() {
      _items = [
        ..._items.take(index),
        ...item.components,
        ..._items.skip(index + 1),
      ];
    });
  }

  Future<void> _addManualItem() async {
    final item = await showAppSheet<AiFoodItem>(context, const _AddItemSheet());
    if (item != null) {
      setState(() => _items = [..._items, item]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final showsResult = _result != null && !_loading && _error == null;
    return AppDetailScaffold(
      title: '拍照识别',
      subtitle: 'AI 估算，整餐可合并、可展开明细',
      onBack: () => context.pop(),
      actions: [
        if (_result != null)
          TextButton(
            onPressed: _loading ? null : _reset,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: EdgeInsets.symmetric(horizontal: t.space.xs),
            ),
            child: const Text('重选'),
          ),
      ],
      bottomBar: showsResult ? _buildBottomBar() : null,
      children: _buildBody(),
    );
  }
}
