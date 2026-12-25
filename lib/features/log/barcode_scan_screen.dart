import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../core/models/food_units.dart';
import '../../core/providers.dart';
import '../../core/services/barcode_food_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/food_source.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/number_input_formatter.dart';
import 'add_food_screen.dart';
import 'custom_food_screen.dart';

typedef BarcodeScannerBuilder = Widget Function(
  BuildContext context,
  ValueChanged<String> onBarcodeDetected,
);

class BarcodeScanScreen extends ConsumerStatefulWidget {
  const BarcodeScanScreen({
    super.key,
    required this.mealType,
    required this.day,
    this.scannerBuilder,
  });

  final String mealType;
  final DateTime day;

  /// Optional override for widget tests so tests can inject a stub scanner
  /// without starting platform camera plugins.
  final BarcodeScannerBuilder? scannerBuilder;

  @override
  ConsumerState<BarcodeScanScreen> createState() => _BarcodeScanScreenState();
}

class _BarcodeScanScreenState extends ConsumerState<BarcodeScanScreen> {
  static const _retailFormats = <BarcodeFormat>[
    BarcodeFormat.ean13,
    BarcodeFormat.ean8,
    BarcodeFormat.upcA,
    BarcodeFormat.upcE,
    BarcodeFormat.code128,
    BarcodeFormat.code39,
    BarcodeFormat.itf14,
    BarcodeFormat.codabar,
  ];

  MobileScannerController? _controller;
  final _manualController = TextEditingController();
  final _amountController = TextEditingController();

  bool _torchOn = false;
  bool _loading = false;
  bool _saving = false;
  String? _activeCode;
  BarcodeLookupResult? _result;

  late String _meal;
  List<FoodUnit> _units = const [];
  FoodUnit? _unit;

  bool get _useLiveCamera => widget.scannerBuilder == null;

  @override
  void initState() {
    super.initState();
    _meal = widget.mealType;
    if (_useLiveCamera) {
      _controller = MobileScannerController(
        formats: _retailFormats,
        detectionSpeed: DetectionSpeed.noDuplicates,
      );
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    _manualController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  double? get _amountValue => parseInputNumber(_amountController.text);

  double? get _gramsValue {
    final amount = _amountValue;
    if (amount == null) return null;
    final unit = _unit;
    return unit == null ? amount : amount * unit.grams;
  }

  void _initPortion(BarcodeProduct product) {
    final units = product.units.isNotEmpty
        ? product.units
        : resolveFoodUnits(
            unitsJson: encodeFoodUnits(product.units),
            portionLabel: product.portionLabel,
            portionGrams: product.defaultPortionGrams,
          );
    final unit = preferredUnit(units, product.portionLabel);
    final amount = unit == null
        ? product.defaultPortionGrams
        : amountForPortion(
            portionGrams: product.defaultPortionGrams,
            unit: unit,
          );
    _units = units;
    _unit = unit;
    _amountController.text = formatEditableNumber(amount);
  }

  void _selectUnit(FoodUnit? unit) {
    final grams = _gramsValue;
    setState(() {
      _unit = unit;
      if (grams != null) {
        _amountController.text = formatEditableNumber(
          unit == null ? grams : grams / unit.grams,
        );
      }
    });
  }

  void _onCameraDetect(BarcodeCapture capture) {
    if (_loading || _result != null) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null || raw.trim().isEmpty) continue;
      final normalized = BarcodeFoodService.normalizeBarcode(raw);
      if (normalized.isEmpty) continue;
      _lookup(normalized);
      return;
    }
  }

  Future<void> _lookup(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _loading) return;
    unawaited(HapticFeedback.lightImpact());
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      final normalized = BarcodeFoodService.normalizeBarcode(trimmed);
      _activeCode = normalized.isNotEmpty ? normalized : trimmed;
      _result = null;
    });
    _manualController.text = _activeCode ?? trimmed;
    await _pauseCamera();

    final result = await ref
        .read(barcodeFoodServiceProvider)
        .lookup(_activeCode ?? trimmed);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _result = result;
      if (result.product != null) {
        _initPortion(result.product!);
      }
    });
  }

  Future<void> _resetScan() async {
    setState(() {
      _loading = false;
      _activeCode = null;
      _result = null;
    });
    await _resumeCamera();
  }

  Future<void> _pauseCamera() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.stop();
      if (mounted && _torchOn) {
        setState(() => _torchOn = false);
      }
    } catch (_) {
      // Camera may not have started (e.g. permission denied).
    }
  }

  Future<void> _resumeCamera() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.start();
    } catch (_) {
      // Handled by errorBuilder.
    }
  }

  Future<void> _toggleTorch() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.toggleTorch();
      if (mounted) {
        setState(() => _torchOn = !_torchOn);
      }
    } catch (_) {
      if (mounted) {
        showAppSnack(context, '当前设备暂不支持切换闪光灯', error: true);
      }
    }
  }

  Future<void> _scanFromGallery() async {
    final controller = _controller;
    if (controller == null) {
      showAppSnack(context, '当前环境不支持从相册识别条码，请手动输入条码', error: true);
      return;
    }
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null || !mounted) return;
      final capture = await controller.analyzeImage(
        file.path,
        formats: _retailFormats,
      );
      if (!mounted) return;
      final raw = capture?.barcodes
          .map((b) => b.rawValue)
          .whereType<String>()
          .firstWhere(
            (value) => BarcodeFoodService.normalizeBarcode(value).isNotEmpty,
            orElse: () => '',
          );
      if (raw == null || raw.isEmpty) {
        showAppSnack(context, '图片中未识别到商品条形码，请换一张或手动输入', error: true);
        return;
      }
      await _lookup(raw);
    } catch (_) {
      if (!mounted) return;
      showAppSnack(context, '从相册识别条码失败，请重试或手动输入', error: true);
    }
  }

  Future<void> _logProduct(BarcodeProduct product) async {
    if (_saving) return;
    final grams = _gramsValue;
    final error = validatePortionGrams(grams);
    if (error != null || grams == null) {
      showAppSnack(context, error ?? '请输入有效份量', error: true);
      return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final db = ref.read(databaseProvider);
    final barcodeService = ref.read(barcodeFoodServiceProvider);
    try {
      final savedFood = await barcodeService.saveToLibrary(product);
      final ratio = grams / 100;
      final calories = savedFood.caloriesPer100g * ratio;
      final id = const Uuid().v4();
      final unit = _unit;
      final amount = unit == null ? null : _amountValue;
      await db.addMealEntry(
        MealEntriesCompanion.insert(
          id: id,
          eatenAt: entryTimeFor(widget.day, _meal),
          mealType: _meal,
          foodId: Value(savedFood.id),
          name: savedFood.name,
          grams: grams,
          unitLabel: Value(unit?.label ?? ''),
          unitGrams: Value<double?>(unit?.grams),
          unitAmount: Value<double?>(amount),
          calories: calories,
          proteinG: savedFood.proteinPer100g * ratio,
          fatG: savedFood.fatPer100g * ratio,
          carbsG: savedFood.carbsPer100g * ratio,
          sodiumMg: savedFood.sodiumPer100g * ratio,
        ),
      );
      ref.invalidate(foodsProvider);
      ref.invalidate(foodHistoryProvider);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '已记入${mealTypeLabel(_meal)}：${savedFood.name} · '
            '${formatNutrient(calories)} kcal',
          ),
          duration: const Duration(seconds: 4),
          persist: false,
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => db.deleteMealEntry(id),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '记录失败：$e', error: true);
    }
  }

  Future<void> _openCreateOrEdit({
    required String barcode,
    BarcodeProduct? product,
    bool autoEstimate = false,
    bool autoLabel = false,
    bool autoPhoto = false,
  }) async {
    final draft = CustomFoodDraft(
      existing: product?.existingFood,
      prefill: product?.existingFood == null ? product?.toFood() : null,
      barcode: barcode,
      autoEstimate: autoEstimate,
      autoLabel: autoLabel,
      autoPhoto: autoPhoto,
    );
    final saved = await context.push<Food>('/food/new', extra: draft);
    if (!mounted || saved == null) return;
    final refreshed = await ref
        .read(barcodeFoodServiceProvider)
        .lookup(barcode);
    if (!mounted) return;
    setState(() {
      _result = refreshed;
      if (refreshed.product != null) {
        _initPortion(refreshed.product!);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final result = _result;
    final product = result?.product;
    return AppDetailScaffold(
      title: '扫码添加',
      subtitle: '${formatDateCn(widget.day)} · ${mealTypeLabel(_meal)}',
      onBack: () => context.pop(),
      actions: [
        if (_useLiveCamera) ...[
          AppIconButton(
            icon: _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
            tooltip: _torchOn ? '关闭闪光灯' : '打开闪光灯',
            filled: true,
            onTap: _toggleTorch,
          ),
          SizedBox(width: t.space.xs),
          AppIconButton(
            icon: Icons.photo_library_rounded,
            tooltip: '从相册识别条码',
            filled: true,
            onTap: _scanFromGallery,
          ),
        ],
      ],
      bottomBar: product != null
          ? PillButton(
              label: '记入${mealTypeLabel(_meal)}',
              icon: Icons.check_rounded,
              style: PillButtonStyle.primary,
              expand: true,
              loading: _saving,
              onPressed: () => _logProduct(product),
            )
          : null,
      slivers: [
        SliverList(
          delegate: SliverChildListDelegate([
            _buildScannerCard(t),
            SizedBox(height: t.space.gap),
            _buildManualBar(t),
            SizedBox(height: t.space.gap),
            if (_loading)
              _buildLoadingCard(t)
            else if (result == null)
              _buildIdleHintCard(t)
            else if (product != null)
              _buildProductCard(t, result, product)
            else if (result.status == BarcodeLookupStatus.notFound)
              _buildNotFoundCard(t, result.barcode)
            else
              _buildErrorCard(t, result),
          ]),
        ),
      ],
    );
  }

  Widget _buildScannerCard(AppTokens t) {
    final showCamera = !_loading && _result == null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(t.radii.card),
      child: Container(
        height: showCamera ? 236 : null,
        constraints: showCamera ? null : const BoxConstraints(minHeight: 88),
        decoration: BoxDecoration(
          color: t.cardMuted,
          borderRadius: BorderRadius.circular(t.radii.card),
        ),
        child: showCamera
            ? Stack(
                fit: StackFit.expand,
                children: [
                  if (widget.scannerBuilder != null)
                    widget.scannerBuilder!(context, _lookup)
                  else
                    MobileScanner(
                      controller: _controller,
                      onDetect: _onCameraDetect,
                      errorBuilder: (context, error) => _buildCameraError(
                        t,
                        error.errorCode ==
                                MobileScannerErrorCode.permissionDenied
                            ? '未获得相机权限，请在系统设置中开启相机权限，或直接手动输入条码'
                            : '相机暂不可用，可从相册选图或手动输入条码',
                      ),
                    ),
                  IgnorePointer(
                    child: Center(
                      child: Container(
                        width: 240,
                        height: 120,
                        decoration: BoxDecoration(
                          border: Border.all(color: t.accentStrong, width: 2),
                          borderRadius: BorderRadius.circular(t.radii.button),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: t.space.md,
                    right: t.space.md,
                    bottom: t.space.sm,
                    child: Center(
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: t.space.md,
                          vertical: t.space.xxs,
                        ),
                        decoration: BoxDecoration(
                          color: t.card.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(t.radii.pill),
                        ),
                        child: Text(
                          '将包装上的条形码对准框内',
                          style: t.text.captionStrong,
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : Padding(
                padding: EdgeInsets.all(t.space.card),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: t.accentSoft,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.qr_code_scanner_rounded,
                        color: t.accentStrong,
                      ),
                    ),
                    SizedBox(width: t.space.md),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _loading ? '正在识别条码…' : '已扫描条码',
                            style: t.text.bodyStrong,
                          ),
                          SizedBox(height: t.space.xxxs),
                          Text(
                            _activeCode ?? '',
                            style: t.text.caption,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    PillButton(
                      label: '继续扫码',
                      style: PillButtonStyle.secondary,
                      onPressed: _resetScan,
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildCameraError(AppTokens t, String message) {
    return Container(
      color: t.cardMuted,
      padding: EdgeInsets.all(t.space.card),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.videocam_off_rounded, size: 28, color: t.textTertiary),
          SizedBox(height: t.space.xs),
          Text(message, textAlign: TextAlign.center, style: t.text.caption),
        ],
      ),
    );
  }

  Widget _buildManualBar(AppTokens t) {
    return AppCard(
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _manualController,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.search,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onSubmitted: _lookup,
              decoration: const InputDecoration(
                hintText: '手动输入条形码（如 690...）',
                prefixIcon: Icon(Icons.dialpad_rounded, size: 20),
                isDense: true,
              ),
            ),
          ),
          SizedBox(width: t.space.sm),
          PillButton(
            label: '查询',
            style: PillButtonStyle.secondary,
            onPressed: () => _lookup(_manualController.text),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingCard(AppTokens t) {
    return AppCard(
      child: Row(
        children: [
          SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: t.accentStrong,
            ),
          ),
          SizedBox(width: t.space.md),
          Expanded(
            child: Text(
              '正在查询条码 ${_activeCode ?? ''} 的营养信息…',
              style: t.text.body,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIdleHintCard(AppTokens t) {
    return AppCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: t.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.inventory_2_outlined,
              size: 19,
              color: t.accentStrong,
            ),
          ),
          SizedBox(width: t.space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('支持常见预包装食品条形码', style: t.text.bodyStrong),
                SizedBox(height: t.space.xxxs),
                Text(
                  '先匹配本机已保存的条码，再查 Open Food Facts、国家营养标签库与追溯平台；缺营养时会尝试用本地食物库或 AI 补全，仍查不到可拍包装营养表或新建一次，之后扫同一条码会自动识别。',
                  style: t.text.caption,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProductCard(
    AppTokens t,
    BarcodeLookupResult result,
    BarcodeProduct product,
  ) {
    final source = foodSourceInfo(product.source);
    final grams = _gramsValue;
    final validGrams = grams != null && validatePortionGrams(grams) == null;
    final ratio = validGrams ? grams / 100 : null;
    final error = validatePortionGrams(grams);
    final isLocal = result.status == BarcodeLookupStatus.foundLocal;

    return AppCard(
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
                    Text(product.name, style: t.text.section),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      '${product.category} · 条码 ${product.barcode}',
                      style: t.text.caption,
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              AppTag(
                label: isLocal ? '已保存' : source.shortLabel,
                foreground: t.accentStrong,
                background: t.accentSoft,
              ),
            ],
          ),
          if (!product.nutritionComplete) ...[
            SizedBox(height: t.space.sm),
            Container(
              padding: EdgeInsets.all(t.space.sm),
              decoration: BoxDecoration(
                color: t.warningSoft,
                borderRadius: BorderRadius.circular(t.radii.button),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: t.warningStrong,
                  ),
                  SizedBox(width: t.space.xs),
                  Expanded(
                    child: Text(
                      '已查到商品名称，但条码库暂无营养数据，且未能自动补全。可点下方「补充营养」让 AI 估算或拍包装营养表填入，保存后下次扫码自动识别。',
                      style: t.text.caption.copyWith(color: t.warningStrong),
                    ),
                  ),
                ],
              ),
            ),
          ],
          SizedBox(height: t.space.md),
          Text('每 100g 营养成分', style: t.text.captionStrong),
          SizedBox(height: t.space.xs),
          Row(
            children: [
              _MacroCell(
                label: '热量',
                value: '${formatNutrient(product.caloriesPer100g)} kcal',
                color: t.accentStrong,
              ),
              _MacroCell(
                label: '蛋白',
                value: '${formatNutrient(product.proteinPer100g)} g',
                color: t.protein,
              ),
              _MacroCell(
                label: '脂肪',
                value: '${formatNutrient(product.fatPer100g)} g',
                color: t.fat,
              ),
              _MacroCell(
                label: '碳水',
                value: '${formatNutrient(product.carbsPer100g)} g',
                color: t.carbs,
              ),
            ],
          ),
          if (product.sodiumPer100g > 0) ...[
            SizedBox(height: t.space.xxs),
            Text(
              '钠 ${formatNutrient(product.sodiumPer100g)} mg / 100g',
              style: t.text.caption,
            ),
          ],
          SizedBox(height: t.space.lg),
          Text('记入餐次', style: t.text.captionStrong),
          SizedBox(height: t.space.xs),
          Wrap(
            spacing: t.space.sm,
            runSpacing: t.space.sm,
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
          SizedBox(height: t.space.md),
          Text('食用份量', style: t.text.captionStrong),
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
          SizedBox(height: t.space.sm),
          TextField(
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: const [DecimalTextInputFormatter()],
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: '数量',
              suffixText: _unit?.label ?? 'g',
              helperText: _unit != null && validGrams
                  ? '约 ${formatNutrient(grams)} g'
                  : null,
              errorText: error,
            ),
          ),
          if (ratio != null) ...[
            SizedBox(height: t.space.md),
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(t.space.sm),
              decoration: BoxDecoration(
                color: t.cardMuted,
                borderRadius: BorderRadius.circular(t.radii.button),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('本次摄入', style: t.text.captionStrong),
                  SizedBox(height: t.space.xxxs),
                  Text(
                    '${formatNutrient(product.caloriesPer100g * ratio)} kcal · '
                    '蛋 ${formatNutrient(product.proteinPer100g * ratio)}g · '
                    '脂 ${formatNutrient(product.fatPer100g * ratio)}g · '
                    '碳 ${formatNutrient(product.carbsPer100g * ratio)}g',
                    style: t.text.captionStrong.copyWith(color: t.accentStrong),
                  ),
                ],
              ),
            ),
          ],
          SizedBox(height: t.space.md),
          Row(
            children: [
              Expanded(
                child: PillButton(
                  label: product.nutritionComplete ? '编辑营养' : '补充营养',
                  icon: Icons.edit_outlined,
                  style: PillButtonStyle.secondary,
                  expand: true,
                  onPressed: () => _openCreateOrEdit(
                    barcode: product.barcode,
                    product: product,
                    autoEstimate: !product.nutritionComplete,
                  ),
                ),
              ),
              SizedBox(width: t.space.sm),
              Expanded(
                child: PillButton(
                  label: '重扫',
                  icon: Icons.refresh_rounded,
                  style: PillButtonStyle.secondary,
                  expand: true,
                  onPressed: _resetScan,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNotFoundCard(AppTokens t, String barcode) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.search_off_rounded, color: t.warningStrong),
              SizedBox(width: t.space.sm),
              Expanded(child: Text('暂未查到该条码商品', style: t.text.bodyStrong)),
            ],
          ),
          SizedBox(height: t.space.xs),
          Text(
            '条码：$barcode。免费条码库暂未收录该商品，可以直接拍包装上的营养成分表、拍照识别商品，或手动填写一次；保存后再扫同一条码会自动识别。',
            style: t.text.caption,
          ),
          SizedBox(height: t.space.md),
          PillButton(
            label: '拍包装营养表',
            icon: Icons.receipt_long_rounded,
            style: PillButtonStyle.primary,
            expand: true,
            onPressed: () =>
                _openCreateOrEdit(barcode: barcode, autoLabel: true),
          ),
          SizedBox(height: t.space.sm),
          Row(
            children: [
              Expanded(
                child: PillButton(
                  label: '拍照识别',
                  icon: Icons.photo_camera_rounded,
                  style: PillButtonStyle.secondary,
                  expand: true,
                  onPressed: () =>
                      _openCreateOrEdit(barcode: barcode, autoPhoto: true),
                ),
              ),
              SizedBox(width: t.space.sm),
              Expanded(
                child: PillButton(
                  label: '手动新建',
                  icon: Icons.edit_outlined,
                  style: PillButtonStyle.secondary,
                  expand: true,
                  onPressed: () => _openCreateOrEdit(barcode: barcode),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildErrorCard(AppTokens t, BarcodeLookupResult result) {
    final normalized = BarcodeFoodService.normalizeBarcode(result.barcode);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline_rounded, color: t.warningStrong),
              SizedBox(width: t.space.sm),
              Expanded(
                child: Text(
                  result.errorMessage ?? '条码查询失败',
                  style: t.text.bodyStrong,
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.md),
          if (normalized.isNotEmpty) ...[
            Row(
              children: [
                Expanded(
                  child: PillButton(
                    label: '重试',
                    icon: Icons.refresh_rounded,
                    style: PillButtonStyle.primary,
                    expand: true,
                    onPressed: () => _lookup(normalized),
                  ),
                ),
                SizedBox(width: t.space.sm),
                Expanded(
                  child: PillButton(
                    label: '手动新建',
                    icon: Icons.add_rounded,
                    style: PillButtonStyle.secondary,
                    expand: true,
                    onPressed: () => _openCreateOrEdit(barcode: normalized),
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
              onPressed: () =>
                  _openCreateOrEdit(barcode: normalized, autoLabel: true),
            ),
          ] else
            PillButton(
              label: '重新扫码',
              icon: Icons.refresh_rounded,
              style: PillButtonStyle.primary,
              expand: true,
              onPressed: _resetScan,
            ),
        ],
      ),
    );
  }
}

class _MacroCell extends StatelessWidget {
  const _MacroCell({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: t.text.caption),
          SizedBox(height: t.space.xxxs),
          Text(
            value,
            style: t.text.captionStrong.copyWith(color: color),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
