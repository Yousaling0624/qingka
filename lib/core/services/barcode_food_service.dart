import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;

import '../db/app_database.dart';
import '../models/food_units.dart';
import '../models/models.dart';
import '../utils/number_format.dart';
import 'food_library_service.dart';

enum BarcodeLookupStatus { foundLocal, foundRemote, notFound, error }

/// A food resolved from a scanned product barcode (local cache or Open Food Facts).
class BarcodeProduct {
  const BarcodeProduct({
    required this.barcode,
    required this.name,
    required this.category,
    required this.caloriesPer100g,
    required this.proteinPer100g,
    required this.fatPer100g,
    required this.carbsPer100g,
    required this.sodiumPer100g,
    required this.defaultPortionGrams,
    required this.portionLabel,
    required this.units,
    required this.source,
    this.brand = '',
    this.nutritionComplete = true,
    this.existingFood,
  });

  final String barcode;
  final String name;
  final String brand;
  final String category;
  final double caloriesPer100g;
  final double proteinPer100g;
  final double fatPer100g;
  final double carbsPer100g;
  final double sodiumPer100g;
  final double defaultPortionGrams;
  final String portionLabel;
  final List<FoodUnit> units;
  final String source;

  /// False when the remote catalog matched the product name/brand but did not
  /// carry nutrition numbers, so the UI prompts the user to fill them in.
  final bool nutritionComplete;

  /// Non-null when this barcode is already saved in the local `Foods` table.
  final Food? existingFood;

  String get foodId =>
      existingFood?.id ?? BarcodeFoodService.foodIdFor(barcode);

  /// Builds a temporary [Food] view for portion sheets or editing forms before
  /// the row is persisted.
  Food toFood(DateTime now) {
    final existing = existingFood;
    if (existing != null) return existing;
    return Food(
      id: foodId,
      name: name,
      pinyin: '',
      category: category,
      caloriesPer100g: caloriesPer100g,
      proteinPer100g: proteinPer100g,
      fatPer100g: fatPer100g,
      carbsPer100g: carbsPer100g,
      sodiumPer100g: sodiumPer100g,
      defaultPortionGrams: defaultPortionGrams,
      portionLabel: portionLabel,
      unitsJson: encodeFoodUnits(units),
      source: source,
      isCustom: false,
      createdAt: now,
      updatedAt: now,
    );
  }

  FoodsCompanion toCompanion() {
    return FoodsCompanion.insert(
      id: foodId,
      name: name,
      pinyin: const Value(''),
      category: category,
      caloriesPer100g: caloriesPer100g,
      proteinPer100g: proteinPer100g,
      fatPer100g: fatPer100g,
      carbsPer100g: carbsPer100g,
      sodiumPer100g: sodiumPer100g,
      defaultPortionGrams: Value(defaultPortionGrams),
      portionLabel: Value(portionLabel),
      unitsJson: Value(encodeFoodUnits(units)),
      source: Value(source),
      isCustom: Value(source == 'custom'),
    );
  }
}

class BarcodeLookupResult {
  const BarcodeLookupResult._({
    required this.status,
    required this.barcode,
    this.product,
    this.errorMessage,
  });

  BarcodeLookupResult.foundLocal(BarcodeProduct product)
    : this._(
        status: BarcodeLookupStatus.foundLocal,
        barcode: product.barcode,
        product: product,
      );

  BarcodeLookupResult.foundRemote(BarcodeProduct product)
    : this._(
        status: BarcodeLookupStatus.foundRemote,
        barcode: product.barcode,
        product: product,
      );

  const BarcodeLookupResult.notFound(String barcode)
    : this._(status: BarcodeLookupStatus.notFound, barcode: barcode);

  const BarcodeLookupResult.error(String barcode, String message)
    : this._(
        status: BarcodeLookupStatus.error,
        barcode: barcode,
        errorMessage: message,
      );

  final BarcodeLookupStatus status;
  final String barcode;
  final BarcodeProduct? product;
  final String? errorMessage;
}

/// Resolves packaged food barcodes locally first, then via key-free public
/// catalogs: Open Food Facts, the China CDC prepackaged food nutrition label
/// database, and the China traceability platform.
///
/// Scanned products use deterministic ids (`barcode-<code>`), or a settings
/// alias when an existing same-name food is reused, so repeat scans work
/// offline without adding a separate table or schema migration.
class BarcodeFoodService {
  BarcodeFoodService(
    this.db, {
    Dio? dio,
    this.foodLibrary,
    this.aiConfigLoader,
    DateTime Function()? clock,
  }) : _dio = dio ?? _defaultDio(),
       _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final Dio _dio;
  final DateTime Function() _clock;

  /// Session cache of remote barcode results (keyed by the scanned code) so
  /// rescanning the same barcode doesn't repeat network lookups. Local `Foods`
  /// rows are always checked first.
  final Map<String, BarcodeLookupResult> _remoteCache = {};

  /// Optional local-library + AI nutrition resolver used when a domestic
  /// barcode catalog only returns a product name (no nutrition numbers).
  final FoodLibraryService? foodLibrary;
  final Future<AiConfig?> Function()? aiConfigLoader;

  static const _offFields =
      'code,product_name,product_name_zh,product_name_zh_hans,'
      'brands,quantity,serving_size,serving_quantity,nutriments,categories_tags';

  /// China CDC National Institute for Nutrition and Health's prepackaged food
  /// nutrition label database. Barcode search returns a JSON list (served as
  /// `text/html`); detail pages hold the official label table (some products
  /// have no detail page yet, in which case only the product name is used).
  static const _chinaLabelSearchUrl =
      'https://nlc.chinanutri.cn/FoodQueryAction!queryFoodList.do';
  static const _chinaLabelDetailBase = 'https://nlc.chinanutri.cn/food/';
  static const _chinaLabelOrigin = 'https://nlc.chinanutri.cn/';

  /// China traceability platform public product lookup: covers newer GS1-69
  /// registrations the label database has not indexed, and returns product
  /// name / brand / spec / manufacturer but no nutrition numbers.
  static const _chinaTraceUrl =
      'https://webapp.chinatrace.org/api/getProductDataPage';

  static Dio _defaultDio() => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 10),
      headers: const {
        'User-Agent':
            'QingKa/1.0 (Android; https://github.com/Yousaling0624/qingka)',
      },
    ),
  );

  /// Extracts digits from a raw barcode string. Returns empty when the input
  /// does not look like a standard retail barcode (6–18 digits).
  static String normalizeBarcode(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 6 || digits.length > 18) return '';
    return digits;
  }

  /// Candidate forms of a barcode for remote lookup.
  ///
  /// GS1 barcodes scanned as UPC-E / UPC-A / EAN-13 sometimes carry different
  /// leading zeros (e.g. `049...` stored as `0049...` in Open Food Facts, or a
  /// 12-digit UPC-A that is an EAN-13 with a leading `0`). Producing the
  /// padded 13/14-digit and unpadded variants avoids false "not found" hits.
  static List<String> lookupCandidates(String normalized) {
    if (normalized.isEmpty) return const [];
    final candidates = <String>[normalized];
    void add(String value) {
      if (value.isNotEmpty &&
          value.length >= 6 &&
          !candidates.contains(value)) {
        candidates.add(value);
      }
    }

    if (normalized.length < 13) {
      add(normalized.padLeft(13, '0'));
      add(normalized.padLeft(14, '0'));
    } else if (normalized.length == 13 && normalized.startsWith('0')) {
      add(normalized.substring(1));
    }
    if (normalized.length == 12 && normalized.startsWith('0')) {
      add(normalized.substring(1));
    }
    return candidates;
  }

  /// Prefix of deterministic `Foods.id` values bound to a scanned barcode.
  static const foodIdPrefix = 'barcode-';
  static const _aliasKeyPrefix = 'barcode.alias.';

  /// Deterministic `Foods.id` for a normalized barcode.
  static String foodIdFor(String barcode) => '$foodIdPrefix$barcode';

  static String _aliasKeyFor(String barcode) => '$_aliasKeyPrefix$barcode';

  Future<BarcodeLookupResult> lookup(String rawCode) async {
    final code = normalizeBarcode(rawCode);
    if (code.isEmpty) {
      return BarcodeLookupResult.error(
        rawCode.trim(),
        '条码格式不正确，请输入 6–18 位商品条形码数字',
      );
    }

    for (final candidate in lookupCandidates(code)) {
      final local = await db.getFoodById(foodIdFor(candidate));
      if (local != null) {
        return BarcodeLookupResult.foundLocal(
          _productFromFood(local.id.replaceFirst(foodIdPrefix, ''), local),
        );
      }
      final aliasId = (await db.getSetting(_aliasKeyFor(candidate)))?.trim();
      if (aliasId != null && aliasId.isNotEmpty) {
        final aliased = await db.getFoodById(aliasId);
        if (aliased != null) {
          return BarcodeLookupResult.foundLocal(
            _productFromFood(candidate, aliased),
          );
        }
      }
    }

    final cached = _remoteCache[code];
    if (cached != null && cached.status != BarcodeLookupStatus.error) {
      return cached;
    }

    // Tracks whether at least one catalog answered (even with "not found" or
    // a rate limit). Only when every source is unreachable do we surface a
    // network error instead of "not found".
    var anySourceReachable = false;

    // 1. Open Food Facts: strongest coverage for imported products.
    try {
      for (final candidate in lookupCandidates(code)) {
        final response = await _dio.get<Map<String, dynamic>>(
          'https://world.openfoodfacts.org/api/v2/product/$candidate.json',
          queryParameters: const {'fields': _offFields},
          options: Options(
            validateStatus: (status) => status != null && status < 500,
          ),
        );
        anySourceReachable = true;
        if (response.statusCode != 200) continue;
        final data = response.data;
        if (data == null || data['status'] == 0) continue;
        final productJson = data['product'];
        if (productJson is! Map) continue;
        final offProduct = parseOpenFoodFactsProduct(
          code,
          Map<String, dynamic>.from(productJson),
        );
        if (offProduct != null) {
          final enriched = await _enrichNutrition(offProduct);
          return _cacheResult(BarcodeLookupResult.foundRemote(enriched));
        }
      }
    } on DioException {
      // Unreachable; the domestic sources below may still answer.
    }

    // 2. China CDC nutrition label database: the only key-free source that
    // returns per-100g nutrition straight from the official label table.
    BarcodeProduct? labelProduct;
    try {
      labelProduct = await _lookupChinaLabelDb(code);
      anySourceReachable = true;
    } on DioException {
      // Unreachable; fall through to the next source.
    }
    if (labelProduct != null && labelProduct.nutritionComplete) {
      final enriched = await _enrichNutrition(labelProduct);
      return _cacheResult(BarcodeLookupResult.foundRemote(enriched));
    }

    // 3. China traceability platform: newer GS1-69 registrations, name/brand/
    // spec only (no nutrition), preferred over a bare name from step 2.
    BarcodeProduct? traceProduct;
    try {
      traceProduct = await _lookupChinaTrace(code);
      anySourceReachable = true;
    } on DioException {
      // Unreachable; keep whatever step 2 returned.
    }

    final matched = traceProduct ?? labelProduct;
    if (matched != null) {
      final enriched = await _enrichNutrition(matched);
      return _cacheResult(BarcodeLookupResult.foundRemote(enriched));
    }

    if (!anySourceReachable) {
      return BarcodeLookupResult.error(code, '网络异常，未能连上条码查询服务，请检查网络后重试');
    }
    return _cacheResult(BarcodeLookupResult.notFound(code));
  }

  BarcodeLookupResult _cacheResult(BarcodeLookupResult result) {
    if (_remoteCache.length >= 80) _remoteCache.clear();
    _remoteCache[result.barcode] = result;
    return result;
  }

  static const _nonFoodKeywords = [
    '纸巾',
    '抽纸',
    '卷纸',
    '湿巾',
    '牙膏',
    '牙刷',
    '洗发',
    '护发',
    '沐浴',
    '香皂',
    '洗衣',
    '洗洁精',
    '洁面',
    '洗面',
    '护肤',
    '面霜',
    '口红',
    '面膜',
    '电池',
    '口罩',
    '垃圾袋',
    '保鲜膜',
    '拖把',
    '螺丝',
    '灯泡',
  ];

  static bool _looksNonFood(String name) =>
      _nonFoodKeywords.any((kw) => name.contains(kw));

  static const _plainWaterKeywords = ['天然水', '纯净水', '矿泉水', '饮用水', '山泉水'];

  static const _flavoredDrinkKeywords = [
    '饮料',
    '饮品',
    '风味',
    '果汁',
    '果味',
    '茶',
    '咖啡',
    '汽水',
    '苏打',
    '可乐',
    '乳',
    '糖',
    '电解质',
    '维生素',
    '能量',
    '气泡',
  ];

  /// True for unflavoured bottled water, whose nutrition label is all zeros.
  static bool _isPlainWater(String name) =>
      _plainWaterKeywords.any(name.contains) &&
      !_flavoredDrinkKeywords.any(name.contains);

  /// Queries the China CDC prepackaged food nutrition label database.
  ///
  /// The search endpoint returns a JSON list (sometimes labelled
  /// `text/html`) with `unid`, `productName` and `barCode`. A matching
  /// product's detail page carries the official label table; most products do
  /// not have one yet, in which case only the name is returned and nutrition
  /// is filled in later by [_enrichNutrition] or the user.
  Future<BarcodeProduct?> _lookupChinaLabelDb(String code) async {
    final search = await _dio.post<dynamic>(
      _chinaLabelSearchUrl,
      data: {'keyword': code},
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: const {
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': _chinaLabelOrigin,
        },
        responseType: ResponseType.plain,
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    if (search.statusCode != 200) return null;
    final hit = pickChinaLabelHit(code, _decodeJson(search.data));
    if (hit == null) return null;
    final name = _cleanString(hit['productName']);
    if (name.isEmpty) return null;
    final unid = _cleanString(hit['unid']);

    if (unid.isNotEmpty) {
      try {
        final detail = await _dio.get<dynamic>(
          '$_chinaLabelDetailBase${Uri.encodeComponent(unid)}.html',
          options: Options(
            headers: const {'Referer': _chinaLabelOrigin},
            responseType: ResponseType.plain,
            validateStatus: (status) => status != null && status < 500,
          ),
        );
        final html = detail.data;
        if (detail.statusCode == 200 && html is String) {
          return parseChinaLabelDetail(
            barcode: code,
            fallbackName: name,
            html: html,
          );
        }
      } on DioException {
        // The detail page is optional; keep the name from the search list.
      }
    }
    return _productWithoutNutrition(
      barcode: code,
      baseName: name,
      brand: '',
      quantity: '',
    );
  }

  /// Picks the exact barcode match from the label database search JSON.
  ///
  /// The endpoint also does fuzzy name matching, so results whose `barCode`
  /// differs from the scanned code are ignored.
  static Map<String, dynamic>? pickChinaLabelHit(String barcode, Object? json) {
    if (json is! List) return null;
    for (final item in json) {
      if (item is! Map) continue;
      if (_cleanString(item['barCode']) == barcode) {
        return Map<String, dynamic>.from(item);
      }
    }
    return null;
  }

  /// Parses a product detail page from the China CDC nutrition label database.
  ///
  /// The page carries `生产厂家 / 品牌 / 食物类别 / 配料 / 净含量 / 条形码` as
  /// `<br>`-separated lines plus a `<table>` nutrition label. Label tables are
  /// often given per serving (e.g. `每份（30克）`) instead of per 100g, so
  /// values are scaled to per 100g/100ml.
  static BarcodeProduct parseChinaLabelDetail({
    required String barcode,
    required String fallbackName,
    required String html,
  }) {
    final intro = _firstGroup(
      html,
      RegExp(
        r'''<div[^>]*class=["']?product_introduce["']?[^>]*>([\s\S]*?)</div>''',
        caseSensitive: false,
      ),
    );
    final scope = intro ?? html;
    final title = _cleanText(
      _firstGroup(
            scope,
            RegExp(r'<h1[^>]*>([\s\S]*?)</h1>', caseSensitive: false),
          ) ??
          '',
    );
    final name = title.isNotEmpty ? title : fallbackName.trim();
    final paragraph =
        _firstGroup(
          scope,
          RegExp(r'<p[^>]*>([\s\S]*?)</p>', caseSensitive: false),
        ) ??
        '';
    final fields = <String, String>{};
    for (final rawLine in paragraph.split(
      RegExp(r'<br\s*/?>', caseSensitive: false),
    )) {
      final line = _cleanText(rawLine);
      final match = RegExp(r'^([^:：]{1,12})[:：]\s*(.*)$').firstMatch(line);
      if (match == null) continue;
      final key = match.group(1)!.trim();
      final value = match.group(2)!.trim();
      if (key.isNotEmpty && value.isNotEmpty) {
        fields.putIfAbsent(key, () => value);
      }
    }

    final brand = fields['品牌'] ?? '';
    final categoryHint = fields['食物类别'] ?? '';
    final netContent = fields['净含量'] ?? '';
    final displayName = _composeDisplayName(name, brand);
    final category = _inferCategory(name: displayName, tags: [categoryHint]);
    final portion = _parsePortion(
      servingQuantity: null,
      servingSize: '',
      quantity: netContent,
      category: category,
    );

    final nutrition = _parseChinaLabelNutrition(html);
    final calories = nutrition?.calories ?? 0;
    final protein = nutrition?.protein ?? 0;
    final fat = nutrition?.fat ?? 0;
    final carbs = nutrition?.carbs ?? 0;
    final sodium = nutrition?.sodium ?? 0;
    final complete = calories > 0 || protein > 0 || fat > 0 || carbs > 0;

    return BarcodeProduct(
      barcode: barcode,
      name: displayName,
      brand: brand,
      category: category,
      caloriesPer100g: calories,
      proteinPer100g: protein,
      fatPer100g: fat,
      carbsPer100g: carbs,
      sodiumPer100g: sodium,
      defaultPortionGrams: portion.grams,
      portionLabel: portion.label,
      units: portion.units,
      source: 'barcode',
      nutritionComplete: complete,
    );
  }

  /// Parses the nutrition table on a label database detail page and scales
  /// every value to per 100g/100ml. Returns null when the table or its serving
  /// basis (`每100克` / `每100毫升` / `每份（30克）`) cannot be understood.
  static ({
    double calories,
    double protein,
    double fat,
    double carbs,
    double sodium,
  })?
  _parseChinaLabelNutrition(String html) {
    final table = _firstGroup(
      html,
      RegExp(r'<table[\s\S]*?</table>', caseSensitive: false),
    );
    if (table == null) return null;
    final rows = <List<String>>[];
    for (final row in RegExp(
      r'<tr[^>]*>([\s\S]*?)</tr>',
      caseSensitive: false,
    ).allMatches(table)) {
      final cells = <String>[];
      for (final cell in RegExp(
        r'<t[dh][^>]*>([\s\S]*?)</t[dh]>',
        caseSensitive: false,
      ).allMatches(row.group(1)!)) {
        cells.add(_cleanText(cell.group(1)!));
      }
      if (cells.isNotEmpty) rows.add(cells);
    }
    if (rows.length < 2) return null;
    final basisGrams = _parseLabelBasisGrams(rows.first);
    if (basisGrams == null || basisGrams <= 0) return null;

    ({String label, String value})? cellOf(List<String> labels) {
      for (final row in rows.skip(1)) {
        if (row.length < 2) continue;
        final key = row.first.replaceAll(RegExp(r'\s+'), '');
        if (labels.any(key.startsWith)) return (label: key, value: row[1]);
      }
      return null;
    }

    final energyCell = cellOf(const ['能量', '热量']);
    final energyRaw = energyCell?.value;
    final proteinRaw = cellOf(const ['蛋白质'])?.value;
    final fatRaw = cellOf(const ['脂肪'])?.value;
    final carbsRaw = cellOf(const ['碳水化合物'])?.value;
    final sodiumRaw = cellOf(const ['钠'])?.value;

    final energyKcal = _parseLabelNumber(
      energyRaw,
      energy: true,
      rowLabel: energyCell?.label,
    );
    final protein = _parseLabelNumber(proteinRaw);
    final fat = _parseLabelNumber(fatRaw);
    final carbs = _parseLabelNumber(carbsRaw);
    final sodium = _parseLabelNumber(sodiumRaw, sodium: true);
    if (energyKcal == null &&
        protein == null &&
        fat == null &&
        carbs == null &&
        sodium == null) {
      return null;
    }

    final scale = 100 / basisGrams;
    return (
      calories: _round1(_clampNonNegative(energyKcal ?? 0) * scale),
      protein: _round1(_clampNonNegative(protein ?? 0) * scale),
      fat: _round1(_clampNonNegative(fat ?? 0) * scale),
      carbs: _round1(_clampNonNegative(carbs ?? 0) * scale),
      sodium: _round1(_clampNonNegative(sodium ?? 0) * scale),
    );
  }

  /// Reads the serving basis from a label table header, e.g. `每100毫升` → 100,
  /// `每份（30克）` → 30, `每1份（30克）` / `每2片（20克）` → the gram figure
  /// in parentheses, or `每份（约30克）` → 30.
  static double? _parseLabelBasisGrams(List<String> header) {
    final pattern = RegExp(
      r'每\s*(?:约\s*)?'
      r'(?:(?:\d+(?:\.\d+)?\s*)?(?:份|袋|包|瓶|盒|罐|支|块|片|杯|条|根|枚))?\s*'
      r'[（(]?\s*(?:约\s*)?'
      r'(\d+(?:\.\d+)?)\s*(千克|克|毫升|升|kg|g|ml|l)',
      caseSensitive: false,
    );
    for (final cell in header) {
      final match = pattern.firstMatch(cell);
      if (match == null) continue;
      final value = double.tryParse(match.group(1)!);
      if (value == null || value <= 0) continue;
      final unit = match.group(2)!.toLowerCase();
      return switch (unit) {
        '千克' || 'kg' || '升' || 'l' => value * 1000,
        _ => value,
      };
    }
    return null;
  }

  /// Parses one nutrient cell. Energy cells are kJ unless labelled kcal;
  /// sodium may be given in g. Returns null for blank/dash cells.
  static double? _parseLabelNumber(
    String? raw, {
    bool energy = false,
    bool sodium = false,
    String? rowLabel,
  }) {
    if (raw == null) return null;
    final text = raw.replaceAll(',', '').trim();
    if (text.isEmpty) return null;
    if (energy) return _parseLabelEnergyKcal(text, rowLabel: rowLabel);
    final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(text);
    if (match == null) return null;
    final value = double.tryParse(match.group(1)!);
    if (value == null) return null;
    if (sodium &&
        RegExp(
          r'^\d+(?:\.\d+)?\s*(g|克)$',
          caseSensitive: false,
        ).hasMatch(text)) {
      return value * 1000;
    }
    return value;
  }

  /// Converts a Chinese label energy cell to kcal. Labels commonly print kJ
  /// first and kcal in parentheses (`678kJ（162kcal）`), so an explicit kcal
  /// figure always wins over the first number; a bare number takes its unit
  /// from the cell or row label and otherwise defaults to kJ.
  static double? _parseLabelEnergyKcal(String text, {String? rowLabel}) {
    final kcal = RegExp(
      r'(\d+(?:\.\d+)?)\s*(?:kcal|千卡|大卡)',
      caseSensitive: false,
    ).firstMatch(text);
    if (kcal != null) return double.tryParse(kcal.group(1)!);
    final kj = RegExp(
      r'(\d+(?:\.\d+)?)\s*(?:kj|千焦)',
      caseSensitive: false,
    ).firstMatch(text);
    final number = kj ?? RegExp(r'(\d+(?:\.\d+)?)').firstMatch(text);
    if (number == null) return null;
    final value = double.tryParse(number.group(1)!);
    if (value == null) return null;
    if (kj != null) return value / 4.184;
    final lowerText = text.toLowerCase();
    final label = rowLabel ?? '';
    final lowerLabel = label.toLowerCase();
    final mentionsKcal =
        lowerText.contains('kcal') ||
        text.contains('千卡') ||
        text.contains('大卡') ||
        lowerLabel.contains('kcal') ||
        label.contains('千卡') ||
        label.contains('大卡');
    final mentionsKj =
        lowerText.contains('kj') ||
        text.contains('千焦') ||
        lowerLabel.contains('kj') ||
        label.contains('千焦');
    if (mentionsKcal && !mentionsKj) return value;
    return value / 4.184;
  }

  /// Queries the China traceability platform for a GS1-69 product. Returns
  /// null when the code is not registered, not activated, or has no product
  /// name (some entries only expose the manufacturer).
  Future<BarcodeProduct?> _lookupChinaTrace(String code) async {
    final response = await _dio.get<dynamic>(
      _chinaTraceUrl,
      queryParameters: {'productCode': code},
      options: Options(
        responseType: ResponseType.plain,
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    if (response.statusCode != 200) return null;
    return parseChinaTraceProduct(code, _decodeJson(response.data));
  }

  /// Parses the traceability platform JSON into a name/brand/spec product
  /// without nutrition numbers. A hit requires a non-empty `itemName`.
  static BarcodeProduct? parseChinaTraceProduct(String barcode, Object? json) {
    if (json is! Map) return null;
    final data = json['data'];
    if (data is! Map) return null;
    final product = data['productBo'];
    if (product is! Map) return null;
    final itemName = _cleanString(product['itemName']);
    if (itemName.isEmpty) return null;
    final brand = _cleanString(product['brandName']);
    var quantity = _cleanString(product['itemSpecification']);
    if (quantity.isEmpty) {
      final net = _cleanString(product['netContent']);
      final unit = _cleanString(product['netContentUnit']);
      quantity = '$net$unit';
    }
    return _productWithoutNutrition(
      barcode: barcode,
      baseName: itemName,
      brand: brand,
      quantity: quantity,
    );
  }

  /// Builds a product matched by name only (no nutrition numbers yet).
  static BarcodeProduct _productWithoutNutrition({
    required String barcode,
    required String baseName,
    required String brand,
    required String quantity,
  }) {
    final fullName = _composeDisplayName(baseName.trim(), brand.trim());
    final category = _inferCategory(name: fullName, tags: const []);
    final portion = _parsePortion(
      servingQuantity: null,
      servingSize: '',
      quantity: quantity,
      category: category,
    );
    return BarcodeProduct(
      barcode: barcode,
      name: fullName,
      brand: brand.trim(),
      category: category,
      caloriesPer100g: 0,
      proteinPer100g: 0,
      fatPer100g: 0,
      carbsPer100g: 0,
      sodiumPer100g: 0,
      defaultPortionGrams: portion.grams,
      portionLabel: portion.label,
      units: portion.units,
      source: 'barcode',
      nutritionComplete: false,
    );
  }

  static Object? _decodeJson(Object? data) {
    if (data is! String) return data;
    final text = data.trim();
    if (text.isEmpty) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  static String _cleanText(String html) => html
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String? _firstGroup(String input, RegExp pattern) {
    final match = pattern.firstMatch(input);
    if (match == null) return null;
    return match.groupCount >= 1 ? match.group(1) : match.group(0);
  }

  /// Fills in missing nutrition (and a matching product name) from the local
  /// food library first, then from the configured AI / local model when one is
  /// available. Never throws: failures leave the product name + portion ready
  /// for manual or AI-label completion.
  Future<BarcodeProduct> _enrichNutrition(BarcodeProduct product) async {
    if (product.nutritionComplete) return product;
    if (_looksNonFood(product.name)) return product;
    // Plain bottled water is a zero-nutrition food; no catalog or AI is needed
    // (and a 0 kcal estimate would otherwise be discarded as "missing").
    if (_isPlainWater(product.name)) {
      return BarcodeProduct(
        barcode: product.barcode,
        name: product.name,
        brand: product.brand,
        category: product.category,
        caloriesPer100g: 0,
        proteinPer100g: 0,
        fatPer100g: 0,
        carbsPer100g: 0,
        sodiumPer100g: 0,
        defaultPortionGrams: product.defaultPortionGrams,
        portionLabel: product.portionLabel,
        units: product.units,
        source: product.source,
        nutritionComplete: true,
      );
    }
    final library = foodLibrary;
    if (library == null) return product;

    try {
      final AiConfig? config = await _loadAiConfig();
      final suggestion = await library.suggestByName(
        name: _nutritionQueryName(product),
        config: config ?? AiConfig.defaults,
      );
      if (suggestion == null || suggestion.caloriesPer100g <= 0) {
        return product;
      }
      final fromAi = !suggestion.fromLibrary;
      final hasSpecificPortion =
          product.units.isNotEmpty || product.defaultPortionGrams != 100;
      final units = hasSpecificPortion ? product.units : suggestion.units;
      final category = product.category != '零食'
          ? product.category
          : suggestion.category;
      return BarcodeProduct(
        barcode: product.barcode,
        name: _preferCleanName(product, suggestion),
        brand: product.brand,
        category: category,
        caloriesPer100g: suggestion.caloriesPer100g,
        proteinPer100g: suggestion.proteinPer100g,
        fatPer100g: suggestion.fatPer100g,
        carbsPer100g: suggestion.carbsPer100g,
        sodiumPer100g: suggestion.sodiumPer100g,
        defaultPortionGrams: hasSpecificPortion
            ? product.defaultPortionGrams
            : suggestion.defaultPortionGrams,
        portionLabel: hasSpecificPortion
            ? product.portionLabel
            : suggestion.portionLabel,
        units: units,
        source: fromAi ? 'ai' : suggestion.source,
        nutritionComplete: true,
      );
    } catch (_) {
      return product;
    }
  }

  Future<AiConfig?> _loadAiConfig() async {
    final loader = aiConfigLoader;
    if (loader == null) return null;
    try {
      return await loader();
    } catch (_) {
      return null;
    }
  }

  /// Queries like "农夫山泉 饮用天然水550ml" contain brand + spec; a cleaner
  /// query for library matching strips trailing package sizes.
  static String _nutritionQueryName(BarcodeProduct product) {
    var name = product.name
        .replaceAll(
          RegExp(
            r'[（(]\s*[\d.]+\s*(ml|g|l|kg|毫升|克|升|千克)[）)]',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(
          RegExp(
            r'\d+(?:\.\d+)?\s*(ml|l|kg|g|毫升|升|千克|克)(?:\s*[×x*]\s*\d+)?',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (name.isEmpty) name = product.name.trim();
    return name;
  }

  static String _preferCleanName(
    BarcodeProduct product,
    FoodSuggestion suggestion,
  ) {
    // Keep the specific packaged product name (it carries the exact flavor),
    // unless the OFF name was pure ASCII/English while AI/library found Chinese.
    final hasChinese = product.name.runes.any(
      (r) => r >= 0x4E00 && r <= 0x9FFF,
    );
    if (!hasChinese && suggestion.name.trim().isNotEmpty) {
      return suggestion.name.trim();
    }
    return product.name;
  }

  /// Persists a scanned product into `Foods` so future scans resolve offline
  /// and meal entries carry a valid `foodId`. When a food with the same name
  /// already exists, keeps that row and stores a barcode-to-food alias instead
  /// of creating a duplicate id for the same product.
  Future<Food> saveToLibrary(BarcodeProduct product) async {
    final barcode = normalizeBarcode(product.barcode);
    final barcodeId = foodIdFor(barcode);
    final byBarcode = await db.getFoodById(barcodeId);
    if (byBarcode != null) return byBarcode;
    final existing = product.existingFood;
    if (existing != null) {
      await db.setSetting(_aliasKeyFor(barcode), existing.id);
      return existing;
    }
    final sameName = await db.findFoodByName(product.name);
    if (sameName != null) {
      await db.setSetting(_aliasKeyFor(barcode), sameName.id);
      return sameName;
    }
    await db.updateFood(product.toCompanion().copyWith(id: Value(barcodeId)));
    await db.setSetting(_aliasKeyFor(barcode), barcodeId);
    return (await db.getFoodById(barcodeId)) ?? product.toFood(_clock());
  }

  static BarcodeProduct _productFromFood(String barcode, Food food) {
    final units = resolveFoodUnits(
      unitsJson: food.unitsJson,
      portionLabel: food.portionLabel,
      portionGrams: food.defaultPortionGrams,
    );
    return BarcodeProduct(
      barcode: barcode,
      name: food.name,
      category: food.category,
      caloriesPer100g: food.caloriesPer100g,
      proteinPer100g: food.proteinPer100g,
      fatPer100g: food.fatPer100g,
      carbsPer100g: food.carbsPer100g,
      sodiumPer100g: food.sodiumPer100g,
      defaultPortionGrams: food.defaultPortionGrams,
      portionLabel: food.portionLabel,
      units: units,
      source: food.source,
      nutritionComplete: true,
      existingFood: food,
    );
  }

  /// Parses an Open Food Facts `product` payload into a [BarcodeProduct].
  static BarcodeProduct? parseOpenFoodFactsProduct(
    String barcode,
    Map<String, dynamic> raw,
  ) {
    final zhHans = _cleanString(raw['product_name_zh_hans']);
    final zh = _cleanString(raw['product_name_zh']);
    final generic = _cleanString(raw['product_name']);
    final baseName = zhHans.isNotEmpty
        ? zhHans
        : zh.isNotEmpty
        ? zh
        : generic;
    final brand = _firstBrand(_cleanString(raw['brands']));
    if (baseName.isEmpty && brand.isEmpty) return null;

    final name = _composeDisplayName(baseName, brand);
    final nutriments = raw['nutriments'] is Map
        ? Map<String, dynamic>.from(raw['nutriments'] as Map)
        : const <String, dynamic>{};

    final calories = _parseCaloriesPer100g(nutriments);
    final protein = _clampNonNegative(_num(nutriments['proteins_100g']) ?? 0);
    final fat = _clampNonNegative(_num(nutriments['fat_100g']) ?? 0);
    final carbs = _clampNonNegative(
      _num(nutriments['carbohydrates_100g']) ?? 0,
    );
    final sodiumMg = _parseSodiumMgPer100g(nutriments);
    final nutritionComplete =
        calories > 0 || protein > 0 || fat > 0 || carbs > 0;

    final category = _inferCategory(
      name: name,
      tags: raw['categories_tags'] is List
          ? (raw['categories_tags'] as List).whereType<String>().toList()
          : const [],
    );

    final portion = _parsePortion(
      servingQuantity: raw['serving_quantity'],
      servingSize: _cleanString(raw['serving_size']),
      quantity: _cleanString(raw['quantity']),
      category: category,
    );

    return BarcodeProduct(
      barcode: barcode,
      name: name,
      brand: brand,
      category: category,
      caloriesPer100g: calories,
      proteinPer100g: protein,
      fatPer100g: fat,
      carbsPer100g: carbs,
      sodiumPer100g: sodiumMg,
      defaultPortionGrams: portion.grams,
      portionLabel: portion.label,
      units: portion.units,
      source: 'barcode',
      nutritionComplete: nutritionComplete,
    );
  }

  static String _cleanString(Object? value) =>
      value is String ? value.trim() : '';

  static String _firstBrand(String raw) {
    if (raw.isEmpty) return '';
    return raw.split(',').first.trim();
  }

  static String _composeDisplayName(String baseName, String brand) {
    if (baseName.isEmpty) return brand;
    if (brand.isEmpty) return baseName;
    if (baseName.toLowerCase().contains(brand.toLowerCase())) return baseName;
    return '$brand $baseName';
  }

  static double? _num(Object? value) {
    if (value is num) return value.isFinite ? value.toDouble() : null;
    if (value is String) {
      final parsed = double.tryParse(value.trim());
      return parsed != null && parsed.isFinite ? parsed : null;
    }
    return null;
  }

  static double _clampNonNegative(double value) => value < 0 ? 0 : value;

  static double _parseCaloriesPer100g(Map<String, dynamic> nutriments) {
    final kcal = _num(nutriments['energy-kcal_100g']);
    if (kcal != null && kcal >= 0) return _round1(kcal);

    final kj = _num(nutriments['energy-kj_100g']);
    if (kj != null && kj >= 0) return _round1(kj / 4.184);

    final energy = _num(nutriments['energy_100g']);
    if (energy != null && energy >= 0) {
      final unit = _cleanString(nutriments['energy_unit']).toLowerCase();
      if (unit == 'kcal') return _round1(energy);
      // Open Food Facts defaults `energy_100g` to kJ.
      return _round1(energy / 4.184);
    }
    return 0;
  }

  static double _parseSodiumMgPer100g(Map<String, dynamic> nutriments) {
    final sodiumG = _num(nutriments['sodium_100g']);
    if (sodiumG != null && sodiumG >= 0) {
      return _round1(sodiumG * 1000);
    }
    final saltG = _num(nutriments['salt_100g']);
    if (saltG != null && saltG >= 0) {
      // 1 g table salt ≈ 400 mg sodium.
      return _round1(saltG * 400);
    }
    return 0;
  }

  static double _round1(double value) => (value * 10).roundToDouble() / 10;

  static ({double grams, String label, List<FoodUnit> units}) _parsePortion({
    required Object? servingQuantity,
    required String servingSize,
    required String quantity,
    required String category,
  }) {
    final servingGrams =
        _validPortion(_num(servingQuantity)) ??
        _extractGramsFromText(servingSize);
    final packageGrams = _extractGramsFromText(quantity);

    final unitName =
        _extractContainerUnit(servingSize) ??
        _extractContainerUnit(quantity) ??
        (category == '饮品' ? '瓶' : '份');

    final units = <FoodUnit>[];
    if (servingGrams != null) {
      units.add(FoodUnit(label: unitName, grams: servingGrams));
    }
    if (packageGrams != null &&
        (servingGrams == null || (packageGrams - servingGrams).abs() >= 1)) {
      final pkgLabel = units.any((u) => u.label == '包装')
          ? '整包'
          : (servingGrams == null ? unitName : '整装');
      units.add(FoodUnit(label: pkgLabel, grams: packageGrams));
    }

    if (units.isNotEmpty) {
      final first = units.first;
      return (grams: first.grams, label: '1${first.label}', units: units);
    }

    return (
      grams: 100,
      label: '${formatNutrient(100)} g',
      units: const <FoodUnit>[],
    );
  }

  static double? _validPortion(double? grams) {
    if (grams == null || !grams.isFinite) return null;
    if (grams < 1 || grams > 3000) return null;
    return _round1(grams);
  }

  static double? _extractGramsFromText(String text) {
    if (text.isEmpty) return null;
    // Prefer the larger package size when several specs are listed (e.g.
    // "500ml*6" or "250ml*4盒"); otherwise use the first stated weight/volume.
    final matches = RegExp(
      r'(\d+(?:\.\d+)?)\s*(千克|毫升|克|升|kg|ml|l|g)(?![a-zA-Z])',
      caseSensitive: false,
    ).allMatches(text);
    double? best;
    for (final match in matches) {
      final value = double.tryParse(match.group(1)!);
      final unit = match.group(2)!.toLowerCase();
      if (value == null || value <= 0) continue;
      final grams = switch (unit) {
        'kg' || '千克' || 'l' || '升' => value * 1000,
        _ => value,
      };
      final valid = _validPortion(grams);
      if (valid == null) continue;
      if (best == null || valid > best) best = valid;
    }
    return best;
  }

  static String? _extractContainerUnit(String text) {
    if (text.isEmpty) return null;
    for (final unit in const [
      '瓶',
      '罐',
      '盒',
      '袋',
      '包',
      '杯',
      '支',
      '根',
      '条',
      '片',
      '块',
    ]) {
      if (text.contains(unit)) return unit;
    }
    return null;
  }

  static String _inferCategory({
    required String name,
    required List<String> tags,
  }) {
    final combined = '${name.toLowerCase()} ${tags.join(' ').toLowerCase()}';
    if (_matchesAny(combined, const [
      'beverage',
      'drink',
      'soda',
      'cola',
      'tea',
      'coffee',
      'juice',
      'water',
      '饮品',
      '饮料',
      '可乐',
      '茶',
      '咖啡',
      '果汁',
      '苏打',
      '矿泉水',
      '天然水',
      '纯净水',
      '饮用水',
      '山泉',
      '气泡水',
    ])) {
      return '饮品';
    }
    if (_matchesAny(combined, const [
      'dairy',
      'milk',
      'yogurt',
      'cheese',
      'soy-milk',
      'tofu',
      '牛奶',
      '酸奶',
      '纯奶',
      '豆浆',
      '豆奶',
      '奶酪',
      '豆腐',
    ])) {
      return '豆奶';
    }
    if (_matchesAny(combined, const [
      'bread',
      'noodle',
      'pasta',
      'rice',
      'cereal',
      'oat',
      'flour',
      '面包',
      '吐司',
      '方便面',
      '挂面',
      '拉面',
      '麦片',
      '燕麦',
      '米饭',
      '馒头',
      '包子',
    ])) {
      return '主食';
    }
    if (_matchesAny(combined, const [
      'meat',
      'poultry',
      'beef',
      'pork',
      'chicken',
      'egg',
      'sausage',
      'ham',
      '鸡胸',
      '牛肉',
      '猪肉',
      '火腿',
      '香肠',
      '卤蛋',
      '鸡蛋',
    ])) {
      return '肉蛋';
    }
    if (_matchesAny(combined, const [
      'fish',
      'seafood',
      'shrimp',
      'tuna',
      '鱼',
      '虾',
      '蟹',
      '海苔',
    ])) {
      return '水产';
    }
    if (_matchesAny(combined, const [
      'sauce',
      'condiment',
      'oil',
      'vinegar',
      'dressing',
      'seasoning',
      '酱油',
      '蚝油',
      '沙拉酱',
      '辣椒酱',
      '调味',
      '食用油',
    ])) {
      return '调味';
    }
    if (_matchesAny(combined, const ['fruit', '水果', '果干'])) {
      return '水果';
    }
    if (_matchesAny(combined, const ['vegetable', '蔬菜', '沙拉'])) {
      return '蔬菜';
    }
    return '零食';
  }

  static bool _matchesAny(String text, List<String> keywords) {
    for (final keyword in keywords) {
      if (text.contains(keyword)) return true;
    }
    return false;
  }
}
