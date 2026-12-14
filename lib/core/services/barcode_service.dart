import 'package:dio/dio.dart';

class BarcodeException implements Exception {
  BarcodeException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Per-100 g nutrition for a packaged product found by barcode.
class BarcodeProduct {
  const BarcodeProduct({
    required this.barcode,
    required this.name,
    required this.brand,
    required this.caloriesPer100g,
    required this.proteinPer100g,
    required this.fatPer100g,
    required this.carbsPer100g,
    required this.sodiumPer100g,
    this.quantityGrams,
    this.category = '零食',
  });

  final String barcode;
  final String name;
  final String brand;
  final double caloriesPer100g;
  final double proteinPer100g;
  final double fatPer100g;
  final double carbsPer100g;
  final double sodiumPer100g;
  final double? quantityGrams;
  final String category;

  /// Default serving: the package weight when it looks reasonable, else 100 g.
  double get defaultGrams {
    final quantity = quantityGrams;
    if (quantity != null && quantity >= 10 && quantity <= 2000) return quantity;
    return 100;
  }
}

/// Looks up packaged foods on Open Food Facts. Kept independent of the local
/// database so it can be tested with a fake HTTP adapter.
class BarcodeService {
  BarcodeService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 20),
              headers: {'User-Agent': 'QingKa/1.1 (local-first diet tracker)'},
            ),
          );

  final Dio _dio;

  static const _fields =
      'product_name,product_name_zh,generic_name,brands,quantity,categories_tags,nutriments';

  Future<BarcodeProduct> lookup(String barcode) async {
    final code = barcode.trim();
    if (code.isEmpty) throw BarcodeException('条码为空');
    Response<dynamic> response;
    try {
      response = await _dio.get<dynamic>(
        'https://world.openfoodfacts.org/api/v2/product/${Uri.encodeComponent(code)}.json',
        queryParameters: {'fields': _fields},
      );
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 404) {
        throw BarcodeException('Open Food Facts 没有收录这个条码');
      }
      throw BarcodeException('无法连接 Open Food Facts，请检查网络后重试');
    } catch (_) {
      throw BarcodeException('查询条码失败，请稍后重试');
    }

    final data = response.data;
    if (data is! Map) {
      throw BarcodeException('条码服务返回了无法识别的数据');
    }
    final map = Map<String, dynamic>.from(data);
    if (map['status'] == 0 || map['product'] is! Map) {
      throw BarcodeException('Open Food Facts 没有收录这个条码');
    }
    return parseProduct(code, Map<String, dynamic>.from(map['product'] as Map));
  }

  /// Pure parser for the Open Food Facts v2 product payload.
  static BarcodeProduct parseProduct(
    String barcode,
    Map<String, dynamic> product,
  ) {
    String text(String key) =>
        (product[key] as Object?)?.toString().trim() ?? '';
    final zhName = text('product_name_zh');
    final baseName = zhName.isNotEmpty ? zhName : text('product_name');
    final generic = text('generic_name');
    final name = baseName.isNotEmpty ? baseName : generic;
    if (name.isEmpty) {
      throw BarcodeException('这个条码的产品没有名称，无法记录');
    }

    final nutriments = product['nutriments'] is Map
        ? Map<String, dynamic>.from(product['nutriments'] as Map)
        : const <String, dynamic>{};
    double numOf(String key) {
      final value = nutriments[key];
      if (value is num) return value.toDouble();
      if (value is String) return double.tryParse(value.trim()) ?? 0;
      return 0;
    }

    var calories = numOf('energy-kcal_100g');
    if (calories <= 0) {
      final kj = numOf('energy_100g') > 0
          ? numOf('energy_100g')
          : numOf('energy-kj_100g');
      if (kj > 0) calories = kj / 4.184;
    }
    var sodiumMg = numOf('sodium_100g') * 1000;
    if (sodiumMg <= 0) {
      // Open Food Facts often reports salt rather than sodium: 1 g salt ≈ 400 mg sodium.
      sodiumMg = numOf('salt_100g') * 400;
    }

    final categories = product['categories_tags'];
    final tags = categories is List
        ? categories.map((e) => e.toString().toLowerCase()).toList()
        : const <String>[];
    final category =
        tags.any(
          (tag) =>
              tag.contains('beverage') ||
              tag.contains('drink') ||
              tag.contains('water'),
        )
        ? '饮品'
        : '零食';

    return BarcodeProduct(
      barcode: barcode,
      name: name,
      brand: text('brands'),
      caloriesPer100g: calories < 0 ? 0 : calories,
      proteinPer100g: numOf('proteins_100g').clamp(0, 100).toDouble(),
      fatPer100g: numOf('fat_100g').clamp(0, 100).toDouble(),
      carbsPer100g: numOf('carbohydrates_100g').clamp(0, 100).toDouble(),
      sodiumPer100g: sodiumMg < 0 ? 0 : sodiumMg,
      quantityGrams: parseQuantityGrams(text('quantity')),
      category: category,
    );
  }

  /// Parses "500 g", "1.5kg", "250 ml" into grams; returns null when unknown.
  static double? parseQuantityGrams(String raw) {
    final match = RegExp(
      r'(\d+(?:[.,]\d+)?)\s*(kg|千克|g|克|ml|毫升|l|升)?',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    if (match == null) return null;
    final value = double.tryParse(match.group(1)!.replaceAll(',', '.'));
    if (value == null || value <= 0) return null;
    final unit = (match.group(2) ?? 'g').toLowerCase();
    return switch (unit) {
      'kg' || '千克' || 'l' || '升' => value * 1000,
      _ => value,
    };
  }
}
