import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/db/app_database.dart';
import '../../core/models/local_model.dart';
import '../../core/models/recognition_progress.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/repositories/meal_log_repository.dart';
import '../../core/services/ai_service.dart';
import '../../core/services/food_library_service.dart';
import '../../core/services/food_name_matcher.dart';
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
import '../../core/widgets/recognition_progress_view.dart';
import 'widgets/ai_item_edit_sheet.dart';
import 'widgets/library_match_panel.dart';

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
  bool _onlineBusy = false;
  bool _strictActive = false;
  RecognitionProgress? _progress;
  List<List<FoodMatchCandidate>> _candidates = [];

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

  DateTime get _eatenAt =>
      ref.read(mealLogRepositoryProvider).eatenAtFor(widget.day, _meal);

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
      _progress = const RecognitionProgress(
        stage: RecognitionStage.preparingImage,
      );
      _strictActive = false;
      _candidates = [];
    });
    try {
      final config = await ref.read(aiConfigProvider.future);
      final result = await ref
          .read(aiServiceProvider)
          .analyzeImage(
            path: path,
            config: config,
            onProgress: (progress) {
              if (!mounted) return;
              setState(() => _progress = progress);
            },
          );
      if (!mounted) return;
      final strict =
          config.effectiveStrictLibraryMatch ||
          result.local ||
          result.fallbackFromCloud;
      setState(
        () => _progress = const RecognitionProgress(
          stage: RecognitionStage.matchingLibrary,
        ),
      );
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
      items = const MealComboService().mergeRecognized(items);
      final library = ref.read(foodLibraryServiceProvider);
      var candidates = <List<FoodMatchCandidate>>[];
      final ocrText = result.ocrText;
      if (!result.mock && strict) {
        // Strict library matching (local model by default, or user-enabled):
        // high-confidence hits bind foodId + library nutrition; other items
        // stay unconfirmed and NEVER auto-create `ai` rows. OCR packaging
        // clues and alternatives participate in multi-path matching.
        final resolved = await library.resolveStrictItems(
          items,
          ocrText: ocrText,
        );
        items = [for (final m in resolved) m.item];
        candidates = [for (final m in resolved) m.candidates];
      } else if (!result.mock) {
        try {
          items = await library.resolveRecognizedItems(items, ocrText: ocrText);
        } catch (_) {
          // Library lookup is best-effort; AI estimates stay usable.
        }
      }
      if (!mounted) return;
      setState(() {
        _result = result;
        _items = List.of(items);
        _candidates = candidates.isEmpty
            ? [for (final _ in items) <FoodMatchCandidate>[]]
            : candidates;
        _strictActive = strict && !result.mock;
        _loading = false;
        _progress = const RecognitionProgress(stage: RecognitionStage.done);
      });
      if (!result.mock && !strict) {
        await library.ensureFoods(items.where((item) => !item.fromLibrary));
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
      _candidates = [for (final _ in items) <FoodMatchCandidate>[]];
      _strictActive = false;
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
      _strictActive = false;
      _candidates = [];
    });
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
      final isMock = _result?.mock ?? false;
      final eatenAt = _eatenAt;
      await ref
          .read(mealLogRepositoryProvider)
          .recordPhotoItems(
            items: _items,
            eatenAt: eatenAt,
            mealType: _meal,
            mock: isMock,
            library: library,
            fallbackPhotoPath: _imagePath,
          );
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

  void _ensureCandidateSlots() {
    while (_candidates.length < _items.length) {
      _candidates.add(const []);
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

  void _bindCandidateFood(int index, Food food) {
    final item = FoodLibraryService.bindFood(food, _items[index]);
    setState(() {
      _items[index] = item;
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
    final previousStage = _progress;
    _progress = const RecognitionProgress(
      stage: RecognitionStage.searchingOnline,
    );
    try {
      final candidate = await showOnlineFoodSearch(
        context,
        initialQuery: _items[index].name,
      );
      if (candidate == null || !mounted) return;
      final saveChoice = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('采纳联网营养'),
          content: Text(
            '已查到「${candidate.displayName}」（${formatNutrient(candidate.caloriesPer100g)} kcal/100g，来源：${candidate.sourceLabel}）。是否同时保存为我的自定义食物，方便下次直接匹配？',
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
      if (saveChoice == true) {
        final saved = await saveOnlineCandidateToLibrary(ref, candidate);
        if (!mounted) return;
        _bindCandidateFood(index, saved);
        ref.invalidate(foodsProvider);
        showAppSnack(context, '已存入食物库并替换该项');
      } else {
        final adopted = candidate
            .toAiFoodItem(_items[index].grams)
            .copyWith(
              bbox: _items[index].bbox,
              photoPath: _items[index].photoPath,
              logOnly: true,
            );
        setState(() {
          _items[index] = adopted;
          if (index < _candidates.length) _candidates[index] = const [];
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _onlineBusy = false;
          _progress = previousStage;
        });
      }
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
    List<FoodMatchCandidate> nextCandidates = const [];
    if (!edited.fromLibrary && _strictActive) {
      try {
        nextCandidates = await FoodNameMatcher.matchTopK(
          ref.read(databaseProvider),
          edited.name,
        );
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _items[index] = edited;
      _ensureCandidateSlots();
      _candidates[index] = nextCandidates;
    });
  }

  void _removeItem(int index) {
    setState(() {
      _items.removeAt(index);
      if (index < _candidates.length) _candidates.removeAt(index);
    });
  }

  Future<void> _splitItem(int index) async {
    final item = _items[index];
    if (item.components.isEmpty) return;
    final db = ref.read(databaseProvider);
    final subCandidates = <List<FoodMatchCandidate>>[
      for (final component in item.components)
        _strictActive
            ? await FoodNameMatcher.matchTopK(db, component.name)
            : const <FoodMatchCandidate>[],
    ];
    if (!mounted) return;
    setState(() {
      _items = [
        ..._items.take(index),
        ...item.components,
        ..._items.skip(index + 1),
      ];
      _candidates = [
        ..._candidates.take(index),
        ...subCandidates,
        ..._candidates.skip(index + 1),
      ];
    });
  }

  Future<void> _addManualItem() async {
    final item = await showAppSheet<AiFoodItem>(context, const _AddItemSheet());
    if (item != null) {
      setState(() {
        _items = [..._items, item];
        _candidates = [..._candidates, const []];
      });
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
