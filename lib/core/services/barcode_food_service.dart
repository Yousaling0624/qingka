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
  Food toFood() {
    final existing = existingFood;
    if (existing != null) return existing;
    final now = DateTime.now();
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

/// Resolves packaged food barcodes locally first, then via Open Food Facts.
///
/// Scanned products use deterministic ids (`barcode-<code>`) so repeat scans
/// work offline without adding a separate table or schema migration.
class BarcodeFoodService {
  BarcodeFoodService(this.db, {Dio? dio, this.foodLibrary, this.aiConfigLoader})
    : _dio = dio ?? _defaultDio();

  final AppDatabase db;
  final Dio _dio;

  /// Session cache of remote barcode results (keyed by the scanned code) so
  /// rescanning the same barcode doesn't burn domestic catalog's tiny
  /// anonymous daily quota. Local `Foods` rows are always checked first.
  final Map<String, BarcodeLookupResult> _remoteCache = {};

  /// Optional local-library + AI nutrition resolver used when a domestic
  /// barcode catalog only returns a product name (no nutrition numbers).
  final FoodLibraryService? foodLibrary;
  final Future<AiConfig?> Function()? aiConfigLoader;

  static const _offFields =
      'code,product_name,product_name_zh,product_name_zh_hans,'
      'brands,quantity,serving_size,serving_quantity,nutriments,categories_tags';

  static const _cnBarcodeUrl = 'https://v1.apizero.cn/api/barcode-lookup';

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

  /// Deterministic `Foods.id` for a normalized barcode.
  static String foodIdFor(String barcode) => 'barcode-$barcode';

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
          _productFromFood(local.id.replaceFirst('barcode-', ''), local),
        );
      }
    }

    final cached = _remoteCache[code];
    if (cached != null && cached.status != BarcodeLookupStatus.error) {
      return cached;
    }

    var offReachable = true;
    var offRateLimited = false;
    try {
      for (final candidate in lookupCandidates(code)) {
        final response = await _dio.get<Map<String, dynamic>>(
          'https://world.openfoodfacts.org/api/v2/product/$candidate.json',
          queryParameters: const {'fields': _offFields},
          options: Options(
            validateStatus: (status) => status != null && status < 500,
          ),
        );
        if (response.statusCode == 429) {
          offRateLimited = true;
          continue;
        }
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
      offReachable = false;
    }

    // Domestic GS1-69 catalog: Open Food Facts has sparse Chinese coverage.
    try {
      final cnResult = await _lookupCnCatalog(code);
      if (cnResult != null) {
        final enriched = await _enrichNutrition(cnResult);
        return _cacheResult(BarcodeLookupResult.foundRemote(enriched));
      }
    } on DioException catch (e) {
      // Quota/rate-limit errors must not masquerade as "product not found".
      final body = e.response?.data;
      final msg = body is Map ? body['msg']?.toString() : null;
      if (e.response?.statusCode == 429 || (msg?.isNotEmpty ?? false)) {
        return BarcodeLookupResult.error(
          code,
          msg != null && msg.isNotEmpty
              ? '国内条码库查询受限：$msg。可手动新建或用 AI/营养表填入'
              : '国内条码库查询受限（免费额度已用完或请求过频），可手动新建或用 AI 填入',
        );
      }
      if (offRateLimited) {
        return BarcodeLookupResult.error(code, '条码查询服务暂时限流，请稍后再试或手动新建该商品');
      }
    }

    if (!offReachable) {
      return BarcodeLookupResult.error(code, '网络异常，未能连上条码查询服务，请检查网络后重试或手动新建');
    }
    if (offRateLimited) {
      return BarcodeLookupResult.error(code, '条码查询服务暂时限流，请稍后再试或手动新建该商品');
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

  /// Queries a key-free Chinese retail barcode catalog (apizero) that covers
  /// GS1-69 products missing from Open Food Facts. Returns null when not found.
  Future<BarcodeProduct?> _lookupCnCatalog(String code) async {
    Response<dynamic> response;
    try {
      response = await _dio.get<dynamic>(
        _cnBarcodeUrl,
        queryParameters: {'barcode': code},
        options: Options(validateStatus: (status) => status != null),
      );
    } on DioException {
      return null;
    }
    final data = response.data;
    if (data is! Map) return null;
    final businessCode = _num(data['code'])?.toInt();
    if (businessCode != 0) {
      final msg = data['msg']?.toString() ?? '';
      // 4030 = anonymous daily quota exhausted, 4029 = QPS rate limit.
      if (businessCode == 4030 ||
          businessCode == 4029 ||
          response.statusCode == 429) {
        throw DioException(
          requestOptions: response.requestOptions,
          response: response,
          type: DioExceptionType.badResponse,
          message: msg,
        );
      }
      return null;
    }
    final payload = data['data'];
    if (payload is! Map || payload['found'] == false) return null;
    final name = _cleanString(payload['name']);
    final brand = _cleanString(payload['brand']);
    final spec = _cleanString(payload['spec']);
    if (name.isEmpty && brand.isEmpty) return null;
    final fullName = _composeDisplayName(name, brand);
    final quantity = spec.isNotEmpty ? spec : name;
    final category = _inferCategory(name: fullName, tags: const []);
    final portion = _parsePortion(
      servingQuantity: null,
      servingSize: '',
      quantity: quantity,
      category: category,
    );
    return BarcodeProduct(
      barcode: code,
      name: fullName,
      brand: brand,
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

  /// Fills in missing nutrition (and a matching product name) from the local
  /// food library first, then from the configured AI / local model when one is
  /// available. Never throws: failures leave the product name + portion ready
  /// for manual or AI-label completion.
  Future<BarcodeProduct> _enrichNutrition(BarcodeProduct product) async {
    final library = foodLibrary;
    if (library == null || product.nutritionComplete) return product;
    if (_looksNonFood(product.name)) return product;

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
  /// already exists, reuses that entry's nutrition/units under the barcode id
  /// instead of failing on duplicates.
  Future<Food> saveToLibrary(BarcodeProduct product) async {
    final barcodeId = foodIdFor(product.barcode);
    final byBarcode = await db.getFoodById(barcodeId);
    if (byBarcode != null) return byBarcode;
    if (product.existingFood != null) return product.existingFood!;
    await db.updateFood(product.toCompanion().copyWith(id: Value(barcodeId)));
    return (await db.getFoodById(barcodeId)) ?? product.toFood();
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
