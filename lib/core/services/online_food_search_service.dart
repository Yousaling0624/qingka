import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/models.dart';
import 'barcode_food_service.dart';

/// One food nutrition candidate found online by name.
class OnlineFoodCandidate {
  const OnlineFoodCandidate({
    required this.name,
    required this.brand,
    required this.caloriesPer100g,
    required this.proteinPer100g,
    required this.fatPer100g,
    required this.carbsPer100g,
    required this.sodiumPer100g,
    required this.source,
    this.category = '菜品',
    this.defaultPortionGrams = 100,
    this.portionLabel = '100 g',
    this.barcode = '',
  });

  final String name;
  final String brand;

  /// `cdc` (中国疾控营养标签库) or `off` (Open Food Facts).
  final String source;
  final String category;
  final double caloriesPer100g;
  final double proteinPer100g;
  final double fatPer100g;
  final double carbsPer100g;
  final double sodiumPer100g;
  final double defaultPortionGrams;
  final String portionLabel;
  final String barcode;

  String get sourceLabel => switch (source) {
    'cdc' => '中国疾控营养库',
    'off' => 'Open Food Facts',
    _ => source,
  };

  String get displayName {
    final b = brand.trim();
    if (b.isEmpty || name.contains(b)) return name.trim();
    return '$b ${name.trim()}';
  }

  /// Converts this candidate to a portioned [AiFoodItem] for [grams].
  /// Unless saved explicitly to the library, online results are `logOnly` so
  /// adopting them never silently creates `source='ai'` rows.
  AiFoodItem toAiFoodItem(double grams) {
    final g = grams.clamp(1.0, 3000.0).toDouble();
    final ratio = g / 100;
    return AiFoodItem(
      name: displayName,
      grams: g,
      calories: caloriesPer100g * ratio,
      proteinG: proteinPer100g * ratio,
      fatG: fatPer100g * ratio,
      carbsG: carbsPer100g * ratio,
      sodiumMg: sodiumPer100g * ratio,
      confidence: 0.95,
      assumptions: ['营养来源：$sourceLabel（每100g换算）'],
      category: category,
      fromLibrary: false,
      logOnly: true,
    );
  }
}

/// Outcome of an online name search.
class OnlineFoodSearchOutcome {
  const OnlineFoodSearchOutcome({required this.items, this.errorMessage});

  final List<OnlineFoodCandidate> items;
  final String? errorMessage;

  bool get hasItems => items.isNotEmpty;
  bool get failed => !hasItems && errorMessage != null;
}

/// Key-free online nutrition search shared by local model and cloud API modes.
///
/// Sources run concurrently (each with its own timeout and error isolation):
/// 1. China CDC National Institute for Nutrition and Health prepackaged food
///    nutrition label database (`nlc.chinanutri.cn`), preferred first in the
///    merged list for Chinese packaged foods.
/// 2. Open Food Facts (`world.openfoodfacts.org/api/v2/search`).
///
/// Results are deduplicated by brand + compact name and validated for sane
/// per-100g nutrition values. Neither source is allowed to block the other.
class OnlineFoodSearchService {
  OnlineFoodSearchService({
    Dio? dio,
    Duration timeout = const Duration(seconds: 7),
  }) : _timeout = timeout,
       _dio = dio ?? _defaultDio(timeout);

  static Dio _defaultDio(Duration timeout) => Dio(
    BaseOptions(
      connectTimeout: timeout,
      receiveTimeout: timeout,
      headers: const {
        'User-Agent':
            'QingKa/1.0 (Android; https://github.com/Yousaling0624/qingka)',
      },
    ),
  );

  final Dio _dio;
  final Duration _timeout;

  static const _cdcSearchUrl =
      'https://nlc.chinanutri.cn/FoodQueryAction!queryFoodList.do';
  static const _cdcDetailBase = 'https://nlc.chinanutri.cn/food/';
  static const _cdcOrigin = 'https://nlc.chinanutri.cn/';
  static const _offSearchUrl = 'https://world.openfoodfacts.org/api/v2/search';
  static const _offFields =
      'code,product_name,product_name_zh,product_name_zh_hans,brands,'
      'categories_tags,nutriments,quantity,serving_size,serving_quantity';

  static const _nonFoodKeywords = [
    '纸巾',
    '抽纸',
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
    '护肤',
    '面霜',
    '口红',
    '面膜',
    '电池',
    '口罩',
    '垃圾袋',
    '保鲜膜',
    '宠物粮',
    '狗粮',
    '猫粮',
  ];

  /// Searches online catalogs for [query]. Never throws for network / HTTP /
  /// timeout errors; returns a partial list plus [OnlineFoodSearchOutcome.errorMessage]
  /// only when both sources failed and no candidates survived.
  Future<OnlineFoodSearchOutcome> search(String query, {int limit = 20}) async {
    final q = query.trim();
    if (q.isEmpty) {
      return const OnlineFoodSearchOutcome(items: []);
    }
    final results = await Future.wait([
      _guardSource(() => _searchCdc(q)),
      _guardSource(() => _searchOff(q)),
    ]);
    final cdc = results[0].value ?? const <OnlineFoodCandidate>[];
    final off = results[1].value ?? const <OnlineFoodCandidate>[];
    final merged = <OnlineFoodCandidate>[];
    final seen = <String>{};
    // Chinese label DB first, then Open Food Facts.
    for (final item in [...cdc, ...off]) {
      if (!_isPlausible(item)) continue;
      final key = _compact('${item.brand}|${item.name}');
      if (key.isEmpty || seen.contains(key)) continue;
      seen.add(key);
      merged.add(item);
      if (merged.length >= limit) break;
    }
    if (merged.isEmpty) {
      final errors = [
        for (final r in results)
          if (r.timedOut) 'timeout',
      ];
      final allFailed = results.every((r) => r.error != null);
      if (allFailed) {
        return OnlineFoodSearchOutcome(
          items: const [],
          errorMessage: errors.length == results.length
              ? '联网查询超时，请检查网络连接后重试'
              : '网络异常，未能连上营养数据库，请稍后重试',
        );
      }
      return const OnlineFoodSearchOutcome(items: []);
    }
    return OnlineFoodSearchOutcome(items: merged);
  }

  Future<_SourceResult> _guardSource(
    Future<List<OnlineFoodCandidate>> Function() run,
  ) async {
    try {
      final list = await run().timeout(_timeout);
      return _SourceResult(value: list);
    } on TimeoutException {
      return const _SourceResult(error: 'timeout', timedOut: true);
    } on DioException catch (e) {
      return _SourceResult(
        error: e.message ?? e.toString(),
        timedOut:
            e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout,
      );
    } catch (e) {
      return _SourceResult(error: e.toString());
    }
  }

  Future<List<OnlineFoodCandidate>> _searchCdc(String query) async {
    final search = await _dio.post<dynamic>(
      _cdcSearchUrl,
      data: {'keyword': query},
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: const {
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': _cdcOrigin,
        },
        responseType: ResponseType.plain,
        receiveTimeout: _timeout,
        sendTimeout: _timeout,
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    if (search.statusCode != 200) {
      throw DioException(
        requestOptions: search.requestOptions,
        message: 'HTTP ${search.statusCode}',
      );
    }
    final decoded = _decodeJson(search.data);
    if (decoded is! List) return const [];
    final rows = <Map<String, dynamic>>[];
    final normalizedQuery = _compact(query);
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final map = Map<String, dynamic>.from(entry);
      final name = (map['productName']?.toString() ?? '').trim();
      final unid = (map['unid']?.toString() ?? '').trim();
      if (name.isEmpty || unid.isEmpty) continue;
      if (_nonFoodKeywords.any(name.contains)) continue;
      // Keep reasonably relevant names first (contain query or share prefix).
      final compactName = _compact(name);
      if (normalizedQuery.length >= 2 &&
          !compactName.contains(normalizedQuery) &&
          !normalizedQuery.contains(compactName)) {
        continue;
      }
      rows.add(map);
      if (rows.length >= 5) break;
    }

    // Prefer the domestic label detail pages; fetch concurrently with short
    // per-detail budgets so slow pages do not stall the whole search.
    final candidates = await Future.wait([
      for (final row in rows) _fetchCdcDetail(row),
    ]);
    final out = <OnlineFoodCandidate>[];
    for (final c in candidates) {
      if (c != null) out.add(c);
    }
    return out;
  }

  Future<OnlineFoodCandidate?> _fetchCdcDetail(Map<String, dynamic> row) async {
    final unid = row['unid'].toString().trim();
    final name = row['productName'].toString().trim();
    final barcode = (row['barCode']?.toString() ?? '').trim();
    try {
      final detail = await _dio.get<dynamic>(
        '$_cdcDetailBase${Uri.encodeComponent(unid)}.html',
        options: Options(
          headers: const {'Referer': _cdcOrigin},
          responseType: ResponseType.plain,
          receiveTimeout: _timeout,
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (detail.statusCode != 200 || detail.data is! String) return null;
      final parsed = BarcodeFoodService.parseChinaLabelDetail(
        barcode: barcode,
        fallbackName: name,
        html: detail.data as String,
      );
      if (!parsed.nutritionComplete) return null;
      return OnlineFoodCandidate(
        name: parsed.name.isEmpty ? name : parsed.name,
        brand: parsed.brand,
        caloriesPer100g: parsed.caloriesPer100g,
        proteinPer100g: parsed.proteinPer100g,
        fatPer100g: parsed.fatPer100g,
        carbsPer100g: parsed.carbsPer100g,
        sodiumPer100g: parsed.sodiumPer100g,
        source: 'cdc',
        category: parsed.category,
        defaultPortionGrams: parsed.defaultPortionGrams,
        portionLabel: parsed.portionLabel,
        barcode: barcode,
      );
    } on DioException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  Future<List<OnlineFoodCandidate>> _searchOff(String query) async {
    final response = await _dio.get<dynamic>(
      _offSearchUrl,
      queryParameters: {
        'search_terms': query,
        'json': 1,
        'page_size': 20,
        'fields': _offFields,
      },
      options: Options(
        receiveTimeout: _timeout,
        sendTimeout: _timeout,
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    if (response.statusCode != 200) {
      throw DioException(
        requestOptions: response.requestOptions,
        message: 'HTTP ${response.statusCode}',
      );
    }
    final data = _decodeJson(response.data);
    if (data is! Map || data['products'] is! List) return const [];
    final products = data['products'] as List;
    final out = <OnlineFoodCandidate>[];
    for (final raw in products) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final code = (map['code']?.toString() ?? '').trim();
      final parsed = BarcodeFoodService.parseOpenFoodFactsProduct(code, map);
      if (parsed == null || !parsed.nutritionComplete) continue;
      if (_nonFoodKeywords.any(parsed.name.contains)) continue;
      out.add(
        OnlineFoodCandidate(
          name: parsed.name,
          brand: parsed.brand,
          caloriesPer100g: parsed.caloriesPer100g,
          proteinPer100g: parsed.proteinPer100g,
          fatPer100g: parsed.fatPer100g,
          carbsPer100g: parsed.carbsPer100g,
          sodiumPer100g: parsed.sodiumPer100g,
          source: 'off',
          category: parsed.category,
          defaultPortionGrams: parsed.defaultPortionGrams,
          portionLabel: parsed.portionLabel,
          barcode: code,
        ),
      );
    }
    return out;
  }

  static bool _isPlausible(OnlineFoodCandidate c) {
    if (c.name.trim().isEmpty) return false;
    final values = [
      c.caloriesPer100g,
      c.proteinPer100g,
      c.fatPer100g,
      c.carbsPer100g,
      c.sodiumPer100g,
    ];
    if (values.any((v) => !v.isFinite || v < 0)) return false;
    // Per-100g sanity bounds: packaged / fresh foods cap around 900 kcal,
    // macros under 100g, sodium under 40000mg (salt itself ~39g Na/100g).
    if (c.caloriesPer100g > 900) return false;
    if (c.proteinPer100g > 100 || c.fatPer100g > 100 || c.carbsPer100g > 100) {
      return false;
    }
    if (c.sodiumPer100g > 40000) return false;
    // Must carry at least some calorie/macronutrient signal; plain water (0 kcal)
    // is accepted only when it is explicitly water.
    if (c.caloriesPer100g <= 0 &&
        c.proteinPer100g <= 0 &&
        c.fatPer100g <= 0 &&
        c.carbsPer100g <= 0) {
      return c.name.contains('水');
    }
    return true;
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

  static String _compact(String value) =>
      value.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  /// Only sends `enable_search: true` to providers that support DashScope's
  /// compatible extension. Returns null for DeepSeek / OpenAI so those default
  /// endpoints are never broken.
  static Map<String, dynamic>? cloudSearchExtraBody({
    required AiConfig config,
  }) {
    if (!config.cloudEnableSearch) return null;
    final host = Uri.tryParse(config.baseUrl.trim())?.host.toLowerCase() ?? '';
    if (host.contains('dashscope.aliyuncs.com') ||
        host.contains('aliyuncs.com') && host.contains('dashscope')) {
      return {'enable_search': true};
    }
    return null;
  }
}

class _SourceResult {
  const _SourceResult({this.value, this.error, this.timedOut = false});

  final List<OnlineFoodCandidate>? value;
  final String? error;
  final bool timedOut;
}
