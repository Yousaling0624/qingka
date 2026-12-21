import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;

import '../db/app_database.dart';
import '../models/food_units.dart';
import '../utils/number_format.dart';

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
  BarcodeFoodService(this.db, {Dio? dio}) : _dio = dio ?? _defaultDio();

  final AppDatabase db;
  final Dio _dio;

  static const _offFields =
      'code,product_name,product_name_zh,product_name_zh_hans,'
      'brands,quantity,serving_size,serving_quantity,nutriments,categories_tags';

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

    final local = await db.getFoodById(foodIdFor(code));
    if (local != null) {
      return BarcodeLookupResult.foundLocal(_productFromFood(code, local));
    }

    try {
      final response = await _dio.get<Map<String, dynamic>>(
        'https://world.openfoodfacts.org/api/v2/product/$code.json',
        queryParameters: const {'fields': _offFields},
        options: Options(
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (response.statusCode == 404) {
        return BarcodeLookupResult.notFound(code);
      }
      final data = response.data;
      if (data == null) {
        return BarcodeLookupResult.notFound(code);
      }
      final status = data['status'];
      final productJson = data['product'];
      if (status == 0 || productJson is! Map) {
        return BarcodeLookupResult.notFound(code);
      }
      final product = parseOpenFoodFactsProduct(
        code,
        Map<String, dynamic>.from(productJson),
      );
      if (product == null) {
        return BarcodeLookupResult.notFound(code);
      }
      return BarcodeLookupResult.foundRemote(product);
    } on DioException catch (e) {
      final message = switch (e.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.sendTimeout => '查询条码超时，请检查网络后重试',
        DioExceptionType.connectionError => '无法连接条码库，请检查网络或手动新建该商品',
        _ => '条码查询失败，请稍后重试或手动新建',
      };
      return BarcodeLookupResult.error(code, message);
    } catch (_) {
      return BarcodeLookupResult.error(code, '解析商品信息失败，可手动新建该商品');
    }
  }

  /// Persists a scanned product into `Foods` so future scans resolve offline
  /// and meal entries carry a valid `foodId`.
  Future<Food> saveToLibrary(BarcodeProduct product) async {
    final existing = await db.getFoodById(product.foodId);
    if (existing != null) return existing;
    await db.updateFood(product.toCompanion());
    return (await db.getFoodById(product.foodId)) ?? product.toFood();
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
    final match = RegExp(
      r'(\d+(?:\.\d+)?)\s*(kg|l|g|ml|克|毫升|千克|升)\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (match == null) return null;
    final value = double.tryParse(match.group(1)!);
    final unit = match.group(2)!.toLowerCase();
    if (value == null) return null;
    final grams = switch (unit) {
      'kg' || '千克' || 'l' || '升' => value * 1000,
      _ => value,
    };
    return _validPortion(grams);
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
