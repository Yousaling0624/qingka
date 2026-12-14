import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../core/models/food_units.dart';
import '../../core/providers.dart';
import '../../core/services/barcode_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/number_input_formatter.dart';
import 'add_food_screen.dart' show entryTimeFor;

enum _ScanPhase { scanning, loading, result, error }

class BarcodeScanScreen extends ConsumerStatefulWidget {
  const BarcodeScanScreen({
    super.key,
    required this.mealType,
    required this.day,
  });

  final String mealType;
  final DateTime day;

  @override
  ConsumerState<BarcodeScanScreen> createState() => _BarcodeScanScreenState();
}

class _BarcodeScanScreenState extends ConsumerState<BarcodeScanScreen> {
  late final MobileScannerController _controller;
  final _grams = TextEditingController();

  _ScanPhase _phase = _ScanPhase.scanning;
  BarcodeProduct? _product;
  Food? _localFood;
  String? _error;
  String? _barcode;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController(
      formats: const [
        BarcodeFormat.ean13,
        BarcodeFormat.ean8,
        BarcodeFormat.upcA,
        BarcodeFormat.upcE,
        BarcodeFormat.code128,
      ],
      detectionSpeed: DetectionSpeed.normal,
    );
  }

  @override
  void dispose() {
    _grams.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_phase != _ScanPhase.scanning) return;
    String? code;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw != null && raw.trim().isNotEmpty) {
        code = raw.trim();
        break;
      }
    }
    if (code == null) return;
    await _lookup(code);
  }

  Future<void> _lookup(String code) async {
    setState(() {
      _barcode = code;
      _phase = _ScanPhase.loading;
      _error = null;
      _product = null;
      _localFood = null;
    });
    await _controller.stop();
    try {
      final local = await ref.read(databaseProvider).findFoodByBarcode(code);
      BarcodeProduct? product;
      if (local != null) {
        product = _productFromFood(local);
      } else {
        product = await ref.read(barcodeServiceProvider).lookup(code);
      }
      if (!mounted) return;
      _grams.text = formatEditableNumber(product.defaultGrams);
      setState(() {
        _localFood = local;
        _product = product;
        _phase = _ScanPhase.result;
      });
    } on BarcodeException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _phase = _ScanPhase.error;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '查询条码失败，请稍后重试';
        _phase = _ScanPhase.error;
      });
    }
  }

  static BarcodeProduct _productFromFood(Food food) {
    return BarcodeProduct(
      barcode: food.barcode ?? '',
      name: food.name,
      brand: '本地食物库',
      caloriesPer100g: food.caloriesPer100g,
      proteinPer100g: food.proteinPer100g,
      fatPer100g: food.fatPer100g,
      carbsPer100g: food.carbsPer100g,
      sodiumPer100g: food.sodiumPer100g,
      category: food.category,
    );
  }

  void _rescan() {
    setState(() {
      _phase = _ScanPhase.scanning;
      _product = null;
      _localFood = null;
      _error = null;
    });
    _controller.start();
  }

  Future<void> _add() async {
    if (_adding) return;
    final product = _product;
    if (product == null) return;
    final grams = parseInputNumber(_grams.text);
    final invalid = validatePortionGrams(grams);
    if (invalid != null) {
      showAppSnack(context, invalid, error: true);
      return;
    }
    final amount = grams!;
    setState(() => _adding = true);
    final db = ref.read(databaseProvider);
    final messenger = ScaffoldMessenger.of(context);
    final id = const Uuid().v4();
    try {
      var foodId = _localFood?.id;
      foodId ??= await _ensureFood(product);
      final ratio = amount / 100;
      await db.addMealEntry(
        MealEntriesCompanion.insert(
          id: id,
          eatenAt: entryTimeFor(widget.day, widget.mealType),
          mealType: widget.mealType,
          foodId: Value(foodId),
          name: product.name,
          grams: amount,
          calories: product.caloriesPer100g * ratio,
          proteinG: product.proteinPer100g * ratio,
          fatG: product.fatPer100g * ratio,
          carbsG: product.carbsPer100g * ratio,
          sodiumMg: product.sodiumPer100g * ratio,
        ),
      );
      ref.invalidate(foodsProvider);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '已添加 ${product.name} · ${formatNutrient(amount)} g · '
            '${formatNutrient(product.caloriesPer100g * ratio)} kcal',
          ),
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => db.deleteMealEntry(id),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _adding = false);
      showAppSnack(context, '添加失败：$e', error: true);
    }
  }

  /// Returns the id of a library row for [product], inserting it as a custom
  /// food the first time the barcode is seen.
  Future<String> _ensureFood(BarcodeProduct product) async {
    final db = ref.read(databaseProvider);
    final byBarcode = await db.findFoodByBarcode(product.barcode);
    if (byBarcode != null) return byBarcode.id;
    final byName = await db.findFoodByName(product.name);
    if (byName != null) {
      if ((byName.barcode ?? '').isEmpty && product.barcode.isNotEmpty) {
        await db.patchFood(
          byName.id,
          FoodsCompanion(
            barcode: Value(product.barcode),
            updatedAt: Value(DateTime.now()),
          ),
        );
      }
      return byName.id;
    }
    final id = const Uuid().v4();
    await db.addCustomFood(
      FoodsCompanion.insert(
        id: id,
        name: product.name,
        pinyin: const Value(''),
        category: product.category,
        caloriesPer100g: product.caloriesPer100g,
        proteinPer100g: product.proteinPer100g,
        fatPer100g: product.fatPer100g,
        carbsPer100g: product.carbsPer100g,
        sodiumPer100g: product.sodiumPer100g,
        defaultPortionGrams: Value(product.defaultGrams),
        portionLabel: Value(
          product.quantityGrams != null
              ? '1 份（${formatNutrient(product.defaultGrams)} g）'
              : '${formatNutrient(product.defaultGrams)} g',
        ),
        unitsJson: Value(
          encodeFoodUnits([FoodUnit(label: '份', grams: product.defaultGrams)]),
        ),
        source: const Value('openfoodfacts'),
        isCustom: const Value(true),
        barcode: Value(product.barcode),
      ),
    );
    return id;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AppDetailScaffold(
      title: '扫描条码',
      subtitle:
          '${formatDateCn(widget.day)} · ${mealTypeLabel(widget.mealType)}',
      onBack: () => context.pop(),
      children: [
        switch (_phase) {
          _ScanPhase.scanning => _buildScanner(t),
          _ScanPhase.loading => _buildLoading(t),
          _ScanPhase.result => BarcodeResultCard(
            product: _product!,
            gramsController: _grams,
            fromLibrary: _localFood != null,
            adding: _adding,
            mealType: widget.mealType,
            onAdd: _add,
            onRescan: _rescan,
          ),
          _ScanPhase.error => _buildError(t),
        },
      ],
    );
  }

  Widget _buildScanner(AppTokens t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(t.radii.card),
          child: SizedBox(
            height: 360,
            child: Stack(
              fit: StackFit.expand,
              children: [
                MobileScanner(
                  controller: _controller,
                  onDetect: _onDetect,
                  errorBuilder: (context, error) => Container(
                    color: t.cardMuted,
                    alignment: Alignment.center,
                    padding: EdgeInsets.all(t.space.lg),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.no_photography_outlined,
                          size: 36,
                          color: t.textSecondary,
                        ),
                        SizedBox(height: t.space.sm),
                        Text(
                          '无法打开相机，请在系统设置中允许轻卡使用相机',
                          textAlign: TextAlign.center,
                          style: t.text.caption,
                        ),
                      ],
                    ),
                  ),
                ),
                IgnorePointer(
                  child: Center(
                    child: Container(
                      width: 250,
                      height: 150,
                      decoration: BoxDecoration(
                        border: Border.all(color: t.onAccent, width: 2.5),
                        borderRadius: BorderRadius.circular(t.radii.button),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: t.space.md),
        Text(
          '把商品包装上的条形码放进框内，支持 EAN-13 / EAN-8 / UPC 和 Code 128。',
          style: t.text.caption.copyWith(height: 1.5),
        ),
        SizedBox(height: t.space.xs),
        Text(
          '识别后通过 Open Food Facts 查询营养；没有收录的条码可手动创建食物。',
          style: t.text.caption.copyWith(height: 1.5),
        ),
      ],
    );
  }

  Widget _buildLoading(AppTokens t) {
    return AppCard(
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: t.space.lg),
        child: Column(
          children: [
            CircularProgressIndicator(strokeWidth: 2, color: t.accentStrong),
            SizedBox(height: t.space.md),
            Text('正在查询 ${_barcode ?? ''}…', style: t.text.bodyStrong),
            SizedBox(height: t.space.xs),
            Text('先查本地食物库，再查 Open Food Facts', style: t.text.caption),
          ],
        ),
      ),
    );
  }

  Widget _buildError(AppTokens t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BentoCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.qr_code_2_rounded,
                    color: t.warningStrong,
                    size: 22,
                  ),
                  SizedBox(width: t.space.sm),
                  Expanded(
                    child: Text(
                      _barcode == null ? '识别失败' : '条码 $_barcode',
                      style: t.text.bodyStrong,
                    ),
                  ),
                ],
              ),
              SizedBox(height: t.space.sm),
              Text(
                _error ?? '没有查询到这款商品',
                style: t.text.caption.copyWith(height: 1.5),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.gap),
        PillButton(
          label: '重新扫描',
          icon: Icons.qr_code_scanner_rounded,
          style: PillButtonStyle.primary,
          expand: true,
          onPressed: _rescan,
        ),
        SizedBox(height: t.space.sm),
        PillButton(
          label: '用这个条码手动创建食物',
          icon: Icons.edit_note_rounded,
          style: PillButtonStyle.secondary,
          expand: true,
          onPressed: () {
            final barcode = _barcode;
            final query = barcode == null ? '' : '?barcode=$barcode';
            context.push('/food/new$query');
          },
        ),
      ],
    );
  }
}

/// Result card extracted for widget tests: shows per-100 g nutrition, an
/// editable gram amount and live calorie preview.
class BarcodeResultCard extends StatefulWidget {
  const BarcodeResultCard({
    super.key,
    required this.product,
    required this.gramsController,
    required this.fromLibrary,
    required this.adding,
    required this.mealType,
    required this.onAdd,
    required this.onRescan,
  });

  final BarcodeProduct product;
  final TextEditingController gramsController;
  final bool fromLibrary;
  final bool adding;
  final String mealType;
  final VoidCallback onAdd;
  final VoidCallback onRescan;

  @override
  State<BarcodeResultCard> createState() => _BarcodeResultCardState();
}

class _BarcodeResultCardState extends State<BarcodeResultCard> {
  @override
  void initState() {
    super.initState();
    widget.gramsController.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.gramsController.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = widget.product;
    final grams = parseInputNumber(widget.gramsController.text) ?? 0;
    final ratio = grams > 0 ? grams / 100 : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppSectionTitle(title: '识别结果'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, style: t.text.section),
                        if (p.brand.isNotEmpty) ...[
                          SizedBox(height: t.space.xxxs),
                          Text(p.brand, style: t.text.caption),
                        ],
                      ],
                    ),
                  ),
                  AppTag(
                    label: widget.fromLibrary ? '本地库' : 'Open Food Facts',
                    foreground: t.accentStrong,
                    background: t.accentSoft,
                  ),
                ],
              ),
              SizedBox(height: t.space.xs),
              Text(
                '条码 ${p.barcode}',
                style: t.text.caption.copyWith(color: t.textTertiary),
              ),
              SizedBox(height: t.space.md),
              Text(
                '每 100g · ${formatNutrient(p.caloriesPer100g)} kcal · '
                '蛋白 ${formatNutrient(p.proteinPer100g)} g · '
                '脂肪 ${formatNutrient(p.fatPer100g)} g · '
                '碳水 ${formatNutrient(p.carbsPer100g)} g · '
                '钠 ${formatNutrient(p.sodiumPer100g)} mg',
                style: t.text.caption.copyWith(height: 1.5),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.gap),
        const AppSectionTitle(title: '份量'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: widget.gramsController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: const [
                  DecimalTextInputFormatter(maxIntegerDigits: 4),
                ],
                decoration: const InputDecoration(
                  labelText: '克数',
                  suffixText: 'g',
                ),
              ),
              SizedBox(height: t.space.md),
              Row(
                children: [
                  Expanded(
                    child: _MacroStat(
                      label: '热量',
                      value:
                          '${formatNutrient(p.caloriesPer100g * ratio)} kcal',
                    ),
                  ),
                  Expanded(
                    child: _MacroStat(
                      label: '蛋白',
                      value: '${formatNutrient(p.proteinPer100g * ratio)} g',
                    ),
                  ),
                  Expanded(
                    child: _MacroStat(
                      label: '脂肪',
                      value: '${formatNutrient(p.fatPer100g * ratio)} g',
                    ),
                  ),
                  Expanded(
                    child: _MacroStat(
                      label: '碳水',
                      value: '${formatNutrient(p.carbsPer100g * ratio)} g',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.gap),
        PillButton(
          label: '添加到${mealTypeLabel(widget.mealType)}',
          icon: Icons.add_rounded,
          style: PillButtonStyle.primary,
          expand: true,
          loading: widget.adding,
          onPressed: widget.adding ? null : widget.onAdd,
        ),
        SizedBox(height: t.space.sm),
        TextButton.icon(
          onPressed: widget.adding ? null : widget.onRescan,
          icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
          label: const Text('重新扫描'),
        ),
        SizedBox(height: t.space.xs),
        Text(
          '添加到餐次时会同时保存到「我的食物」，之后可在搜索里直接找到。',
          style: t.text.caption.copyWith(height: 1.5),
        ),
      ],
    );
  }
}

class _MacroStat extends StatelessWidget {
  const _MacroStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: t.text.caption),
        SizedBox(height: t.space.xxxs),
        Text(value, style: t.text.captionStrong),
      ],
    );
  }
}
