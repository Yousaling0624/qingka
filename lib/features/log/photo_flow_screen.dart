import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/services/ai_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/common.dart';

class PhotoFlowScreen extends ConsumerStatefulWidget {
  const PhotoFlowScreen({super.key, required this.mealType, required this.day});

  final String mealType;
  final DateTime day;

  @override
  ConsumerState<PhotoFlowScreen> createState() => _PhotoFlowScreenState();
}

class _PhotoFlowScreenState extends ConsumerState<PhotoFlowScreen> {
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
          .analyzeImage(
            path: path,
            config: config,
            db: ref.read(databaseProvider),
          );
      if (!mounted) return;
      setState(() {
        _result = result;
        _items = List.of(result.items);
        _loading = false;
      });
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
    setState(() {
      _result = result;
      _items = List.of(result.items);
      _imagePath = null;
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_items.isEmpty || _saving) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final db = ref.read(databaseProvider);
      final eatenAt = _eatenAt;
      // One transaction for the whole batch: a failure while saving item N
      // must not leave items 1..N-1 behind as half a meal.
      await db.transaction(() async {
        for (final item in _items) {
          await db.addMealEntry(
            MealEntriesCompanion.insert(
              id: const Uuid().v4(),
              eatenAt: eatenAt,
              mealType: _meal,
              name: item.name,
              grams: item.grams,
              calories: item.calories,
              proteinG: item.proteinG,
              fatG: item.fatG,
              carbsG: item.carbsG,
              sodiumMg: item.sodiumMg,
              photoPath: Value(_imagePath),
              aiConfidence: Value(item.confidence),
            ),
          );
        }
      });
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '已保存 ${_items.length} 项 · ${_totalCalories.round()} kcal',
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
      builder: (_) => _GramsDialog(
        title: '修改 ${item.name} 的份量',
        initial: item.grams.round().toString(),
      ),
    );
    if (value == null || value <= 0 || value > 3000) return;
    setState(() => _items[index] = item.scaledTo(value));
  }

  Future<void> _addManualItem() async {
    final item = await showDialog<AiFoodItem>(
      context: context,
      builder: (_) => const _ManualItemDialog(),
    );
    if (item != null) {
      setState(() => _items = [..._items, item]);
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
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: '返回',
                      onTap: () => context.pop(),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '拍照识别',
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'AI 估算，结果可以逐项修正',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_result != null)
                      TextButton(
                        onPressed: _loading
                            ? null
                            : () => setState(() {
                                _result = null;
                                _items = [];
                                _error = null;
                                _imagePath = null;
                              }),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.mint,
                        ),
                        child: const Text('重选'),
                      ),
                  ],
                ),
              ),
              Expanded(child: _buildBody()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return Center(
        child: GlassCard(
          radius: 26,
          padding: const EdgeInsets.all(26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 34,
                height: 34,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: AppColors.mint,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                '正在识别食物…',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                '通常需要 3–8 秒，请保持网络畅通。',
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.muted.withValues(alpha: 0.9),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: GlassCard(
            radius: 26,
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.cloud_off_rounded,
                  size: 38,
                  color: AppColors.orange,
                ),
                const SizedBox(height: 12),
                const Text(
                  '识别没有完成',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 7),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.muted,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 16),
                if (_imagePath != null)
                  FilledButton.icon(
                    onPressed: _analyze,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('重试'),
                  ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () {
                    final day = Uri.encodeComponent(
                      widget.day.toIso8601String(),
                    );
                    context.push('/add-food?meal=$_meal&day=$day');
                  },
                  child: const Text('先手动添加'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (_result == null) {
      return _buildPicker();
    }
    return _buildResult();
  }

  Widget _buildPicker() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        GlassCard(
          radius: 28,
          padding: const EdgeInsets.fromLTRB(22, 28, 22, 24),
          child: Column(
            children: [
              Container(
                width: 74,
                height: 74,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.mint.withValues(alpha: 0.10),
                  border: Border.all(
                    color: AppColors.mint.withValues(alpha: 0.22),
                  ),
                ),
                child: const Icon(
                  Icons.camera_alt_rounded,
                  size: 32,
                  color: AppColors.mint,
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                '拍一张，或者从相册选一张',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 7),
              const Text(
                '尽量俯拍、光线充足，把整盘食物放进画面。酱汁和油会影响估算，保存前可以改份量。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.muted,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _pick(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt_rounded, size: 19),
                      label: const Text('拍照'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pick(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_rounded, size: 18),
                      label: const Text('相册'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        TextButton.icon(
          onPressed: _demo,
          style: TextButton.styleFrom(foregroundColor: AppColors.orange),
          icon: const Icon(Icons.science_rounded, size: 18),
          label: const Text('先用演示识别看看'),
        ),
        const SizedBox(height: 18),
        const GlassCard(
          radius: 20,
          padding: EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 17,
                color: AppColors.muted,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  '没有配置 API Key 时，识别会返回固定的演示结果。到「我的 → AI 识别」里配置后即可识别真实照片。',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: AppColors.muted,
                    height: 1.55,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildResult() {
    final result = _result!;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            children: [
              if (_imagePath != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: Image.file(
                    File(_imagePath!),
                    height: 176,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      height: 120,
                      alignment: Alignment.center,
                      color: Colors.white.withValues(alpha: 0.04),
                      child: const Text(
                        '图片预览不可用',
                        style: TextStyle(fontSize: 11, color: AppColors.muted),
                      ),
                    ),
                  ),
                ),
              if (_imagePath != null) const SizedBox(height: 12),
              if (result.mock)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: AppColors.orange.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: AppColors.orange.withValues(alpha: 0.24),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.science_rounded,
                        size: 18,
                        color: AppColors.orange,
                      ),
                      const SizedBox(width: 9),
                      const Expanded(
                        child: Text(
                          '这是演示结果。配置 API Key 后可识别真实照片。',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.orange,
                            height: 1.45,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => context.push('/settings/ai'),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.orange,
                          minimumSize: const Size(0, 30),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        child: const Text('去配置'),
                      ),
                    ],
                  ),
                ),
              if (result.note != null && result.note!.isNotEmpty) ...[
                Text(
                  result.note!,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.muted,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              for (var i = 0; i < _items.length; i++) ...[
                _AiItemCard(
                  item: _items[i],
                  onEditGrams: () => _editGrams(i),
                  onRemove: () => setState(() => _items.removeAt(i)),
                ),
                const SizedBox(height: 9),
              ],
              OutlinedButton.icon(
                onPressed: _addManualItem,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('补充一项'),
              ),
              const SizedBox(height: 14),
              GlassCard(
                radius: 22,
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Text(
                          '这一餐合计',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${_totalCalories.round()} kcal',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.mint,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: StatColumn(
                            label: '蛋白',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.proteinG).round()}',
                            unit: 'g',
                          ),
                        ),
                        Expanded(
                          child: StatColumn(
                            label: '脂肪',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.fatG).round()}',
                            unit: 'g',
                          ),
                        ),
                        Expanded(
                          child: StatColumn(
                            label: '碳水',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.carbsG).round()}',
                            unit: 'g',
                          ),
                        ),
                        Expanded(
                          child: StatColumn(
                            label: '钠',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.sodiumMg).round()}',
                            unit: 'mg',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                '记到哪一餐',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final meal in const [
                    'breakfast',
                    'lunch',
                    'dinner',
                    'snack',
                  ])
                    GlassPill(
                      label: mealTypeLabel(meal),
                      selected: _meal == meal,
                      onTap: () => setState(() => _meal = meal),
                    ),
                ],
              ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _saving || _items.isEmpty ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded, size: 19),
              label: Text(
                _saving
                    ? '保存中…'
                    : '保存到${mealTypeLabel(_meal)} · ${_totalCalories.round()} kcal',
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AiItemCard extends StatelessWidget {
  const _AiItemCard({
    required this.item,
    required this.onEditGrams,
    required this.onRemove,
  });

  final AiFoodItem item;
  final VoidCallback onEditGrams;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final confidenceColor = item.confidence >= 0.75
        ? AppColors.mint
        : item.confidence >= 0.5
        ? AppColors.orange
        : AppColors.red;
    final confidenceLabel = item.confidence >= 0.75
        ? '高'
        : item.confidence >= 0.5
        ? '中'
        : '低';
    final ranges = <String>[];
    if (item.gramsMin != null && item.gramsMax != null) {
      ranges.add('份量 ${item.gramsMin!.round()}–${item.gramsMax!.round()}g');
    }
    if (item.caloriesMin != null && item.caloriesMax != null) {
      ranges.add(
        '热量 ${item.caloriesMin!.round()}–${item.caloriesMax!.round()} kcal',
      );
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: confidenceColor.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '置信度 $confidenceLabel',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: confidenceColor,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              GestureDetector(
                onTap: onRemove,
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: AppColors.muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              GestureDetector(
                onTap: onEditGrams,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.mint.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: AppColors.mint.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        formatGrams(item.grams),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.mint,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.edit_rounded,
                        size: 12,
                        color: AppColors.mint,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${item.calories.round()} kcal',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '蛋白 ${item.proteinG.round()}g · 脂肪 ${item.fatG.round()}g · 碳水 ${item.carbsG.round()}g',
            style: const TextStyle(fontSize: 9.5, color: AppColors.muted),
          ),
          if (ranges.isNotEmpty) ...[
            const SizedBox(height: 7),
            Text(
              ranges.join(' · '),
              style: const TextStyle(fontSize: 10, color: AppColors.muted),
            ),
          ],
          if (item.assumptions.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '假设：${item.assumptions.join('；')}',
              style: const TextStyle(
                fontSize: 10,
                color: AppColors.muted,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _GramsDialog extends StatefulWidget {
  const _GramsDialog({required this.title, required this.initial});

  final String title;
  final String initial;

  @override
  State<_GramsDialog> createState() => _GramsDialogState();
}

class _GramsDialogState extends State<_GramsDialog> {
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

class _ManualItemDialog extends StatefulWidget {
  const _ManualItemDialog();

  @override
  State<_ManualItemDialog> createState() => _ManualItemDialogState();
}

class _ManualItemDialogState extends State<_ManualItemDialog> {
  final _name = TextEditingController();
  final _grams = TextEditingController(text: '100');
  final _calories = TextEditingController();
  final _protein = TextEditingController();
  final _fat = TextEditingController();
  final _carbs = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _grams.dispose();
    _calories.dispose();
    _protein.dispose();
    _fat.dispose();
    _carbs.dispose();
    super.dispose();
  }

  void _submit() {
    final itemName = _name.text.trim();
    final itemGrams = double.tryParse(_grams.text.trim());
    final itemCalories = double.tryParse(_calories.text.trim());
    if (itemName.isEmpty ||
        itemGrams == null ||
        itemGrams <= 0 ||
        itemCalories == null ||
        itemCalories <= 0) {
      setState(() => _error = '请填写名称、份量和热量');
      return;
    }
    Navigator.pop(
      context,
      AiFoodItem(
        name: itemName,
        grams: itemGrams,
        calories: itemCalories,
        proteinG: double.tryParse(_protein.text.trim()) ?? 0,
        fatG: double.tryParse(_fat.text.trim()) ?? 0,
        carbsG: double.tryParse(_carbs.text.trim()) ?? 0,
        sodiumMg: 0,
        confidence: 1,
        assumptions: const ['手动补充'],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('补充一项'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(labelText: '食物名称'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _grams,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '份量',
                      suffixText: 'g',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _calories,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '热量',
                      suffixText: 'kcal',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _protein,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '蛋白',
                      suffixText: 'g',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _fat,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '脂肪',
                      suffixText: 'g',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _carbs,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: '碳水',
                suffixText: 'g',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(fontSize: 11, color: AppColors.red),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('添加')),
      ],
    );
  }
}
