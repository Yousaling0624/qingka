import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/barcode_food_service.dart';
import 'package:qingka/core/services/food_library_service.dart';

class _FakeFoodLibrary extends FoodLibraryService {
  _FakeFoodLibrary(super.db, super.ai, this.onSuggest);

  final Future<FoodSuggestion?> Function(String name, AiConfig config)
  onSuggest;
  int calls = 0;

  @override
  Future<FoodSuggestion?> suggestByName({
    required String name,
    required AiConfig config,
  }) {
    calls++;
    return onSuggest(name, config);
  }
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  int calls = 0;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    return handler(options);
  }
}

ResponseBody _jsonResponse(Map<String, dynamic> body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

FoodSuggestion _suggestion({
  required String name,
  double calories = 180,
  bool fromLibrary = true,
  String category = '零食',
}) {
  return FoodSuggestion(
    name: name,
    category: category,
    caloriesPer100g: calories,
    proteinPer100g: 5,
    fatPer100g: 6,
    carbsPer100g: 30,
    sodiumPer100g: 80,
    defaultPortionGrams: 30,
    portionLabel: '1袋',
    units: const [],
    fromLibrary: fromLibrary,
    source: fromLibrary ? 'chain' : 'ai',
  );
}

void main() {
  group('BarcodeFoodService.normalizeBarcode', () {
    test('extracts valid retail digits and rejects invalid inputs', () {
      expect(
        BarcodeFoodService.normalizeBarcode(' 6901-2345 67890 '),
        '6901234567890',
      );
      expect(BarcodeFoodService.normalizeBarcode('12345678'), '12345678');
      expect(BarcodeFoodService.normalizeBarcode('12345'), '');
      expect(BarcodeFoodService.normalizeBarcode('abc'), '');
    });
  });

  group('BarcodeFoodService.parseOpenFoodFactsProduct', () {
    test('parses Chinese name, brand, kcal, sodium and beverage units', () {
      final product = BarcodeFoodService.parseOpenFoodFactsProduct(
        '6921168593910',
        {
          'product_name': 'Oriental Leaf Oolong Tea',
          'product_name_zh': '东方树叶 乌龙茶',
          'brands': '农夫山泉, Nongfu Spring',
          'quantity': '500 ml',
          'serving_size': '1瓶 (500ml)',
          'categories_tags': ['en:beverages', 'en:unsweetened-beverages'],
          'nutriments': {
            'energy-kcal_100g': 0,
            'proteins_100g': 0,
            'fat_100g': 0,
            'carbohydrates_100g': 0.5,
            'sodium_100g': 0.015,
          },
        },
      );

      expect(product, isNotNull);
      expect(product!.name, '农夫山泉 东方树叶 乌龙茶');
      expect(product.category, '饮品');
      expect(product.caloriesPer100g, 0);
      expect(product.carbsPer100g, 0.5);
      expect(product.sodiumPer100g, closeTo(15, 0.1));
      expect(product.defaultPortionGrams, 500);
      expect(product.portionLabel, '1瓶');
      expect(product.units.first.label, '瓶');
      expect(product.units.first.grams, 500);
      expect(product.nutritionComplete, isTrue);
    });

    test('converts energy in kJ and salt in g when kcal/sodium are absent', () {
      final product = BarcodeFoodService.parseOpenFoodFactsProduct(
        '6900000000001',
        {
          'product_name_zh_hans': '全麦吐司',
          'brands': '桃李',
          'quantity': '400g',
          'serving_quantity': 40,
          'serving_size': '1片 (40g)',
          'categories_tags': ['en:breads'],
          'nutriments': {
            'energy_100g': 1046,
            'energy_unit': 'kJ',
            'proteins_100g': 9.2,
            'fat_100g': 3.5,
            'carbohydrates_100g': 45.0,
            'salt_100g': 1.0,
          },
        },
      );

      expect(product, isNotNull);
      expect(product!.category, '主食');
      expect(product.caloriesPer100g, closeTo(250, 0.5));
      expect(product.sodiumPer100g, closeTo(400, 0.5));
      expect(product.defaultPortionGrams, 40);
      expect(product.portionLabel, '1片');
      expect(product.units.length, 2);
      expect(product.units[0].label, '片');
      expect(product.units[1].grams, 400);
    });

    test('flags incomplete nutrition when catalog has only product name', () {
      final product = BarcodeFoodService.parseOpenFoodFactsProduct(
        '6900000000002',
        {'product_name': '未知小零食', 'nutriments': <String, dynamic>{}},
      );

      expect(product, isNotNull);
      expect(product!.nutritionComplete, isFalse);
      expect(product.category, '零食');
    });
  });

  group('BarcodeFoodService.lookup & saveToLibrary', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() => db.close());

    test('resolves local cached barcode without network request', () async {
      final adapter = _StubAdapter((_) => throw StateError('unexpected HTTP'));
      final dio = Dio()..httpClientAdapter = adapter;
      final service = BarcodeFoodService(db, dio: dio);

      await db.addCustomFood(
        FoodsCompanion.insert(
          id: BarcodeFoodService.foodIdFor('6901234567890'),
          name: '伊利纯牛奶',
          category: '豆奶',
          caloriesPer100g: 64,
          proteinPer100g: 3.2,
          fatPer100g: 3.6,
          carbsPer100g: 4.8,
          sodiumPer100g: 60,
          defaultPortionGrams: const Value(250),
          portionLabel: const Value('1盒'),
          source: const Value('barcode'),
        ),
      );

      final result = await service.lookup('6901234567890');
      expect(result.status, BarcodeLookupStatus.foundLocal);
      expect(result.product?.name, '伊利纯牛奶');
      expect(adapter.calls, 0);
    });

    test('fetches from Open Food Facts and caches on saveToLibrary', () async {
      final adapter = _StubAdapter(
        (_) => _jsonResponse({
          'status': 1,
          'product': {
            'product_name_zh': '零度可乐',
            'brands': '可口可乐',
            'quantity': '330ml',
            'categories_tags': ['en:beverages'],
            'nutriments': {
              'energy-kcal_100g': 0,
              'proteins_100g': 0,
              'fat_100g': 0,
              'carbohydrates_100g': 0,
              'sodium_100g': 0.012,
            },
          },
        }),
      );
      final dio = Dio()..httpClientAdapter = adapter;
      final service = BarcodeFoodService(db, dio: dio);

      final first = await service.lookup('6901939621257');
      expect(first.status, BarcodeLookupStatus.foundRemote);
      expect(first.product?.name, '可口可乐 零度可乐');
      expect(adapter.calls, 1);

      final saved = await service.saveToLibrary(first.product!);
      expect(saved.id, 'barcode-6901939621257');
      expect(saved.source, 'barcode');

      final second = await service.lookup('6901939621257');
      expect(second.status, BarcodeLookupStatus.foundLocal);
      expect(adapter.calls, 1);
    });

    test('returns notFound on 404 or status 0', () async {
      final adapter = _StubAdapter(
        (_) => _jsonResponse({'status': 0}, statusCode: 404),
      );
      final dio = Dio()..httpClientAdapter = adapter;
      final service = BarcodeFoodService(db, dio: dio);

      final result = await service.lookup('6999999999999');
      expect(result.status, BarcodeLookupStatus.notFound);
      expect(result.barcode, '6999999999999');
    });

    test('returns error on invalid barcode without hitting network', () async {
      final adapter = _StubAdapter((_) => throw StateError('unexpected HTTP'));
      final dio = Dio()..httpClientAdapter = adapter;
      final service = BarcodeFoodService(db, dio: dio);

      final result = await service.lookup('123');
      expect(result.status, BarcodeLookupStatus.error);
      expect(result.errorMessage, isNotEmpty);
      expect(adapter.calls, 0);
    });

    test('falls back to Chinese barcode catalog and enriches nutrition from local library', () async {
      final adapter = _StubAdapter((options) {
        if (options.uri.host == 'world.openfoodfacts.org') {
          return _jsonResponse({'status': 0}, statusCode: 404);
        }
        return _jsonResponse({
          'code': 0,
          'msg': '成功',
          'data': {
            'name': '脉动维生素饮料（水蜜桃口味）600ml',
            'brand': '达能',
            'spec': '600ml',
            'found': true,
          },
        });
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final library = _FakeFoodLibrary(
        db,
        _stubAi(),
        (name, config) async =>
            _suggestion(name: name, calories: 20, fromLibrary: true),
      );
      final service = BarcodeFoodService(db, dio: dio, foodLibrary: library);

      final result = await service.lookup('6902538005141');
      expect(result.status, BarcodeLookupStatus.foundRemote);
      final product = result.product!;
      expect(product.name, contains('脉动'));
      expect(product.caloriesPer100g, 20);
      expect(product.nutritionComplete, isTrue);
      expect(product.source, 'chain');
      // 600ml spec from the package is preserved rather than replaced by 30g.
      expect(product.defaultPortionGrams, 600);
      expect(library.calls, 1);
      expect(adapter.calls, 2); // 1 OFF + 1 domestic catalog
    });

    test('enriches missing OFF nutrition via AI suggestion', () async {
      final adapter = _StubAdapter((options) {
        if (options.uri.host == 'world.openfoodfacts.org') {
          return _jsonResponse({
            'status': 1,
            'product': {
              'product_name_zh': '某种国产零食',
              'brands': '某牌',
              'quantity': '100克',
              'nutriments': <String, dynamic>{},
            },
          });
        }
        throw StateError(
          'domestic lookup should not run when OFF finds product',
        );
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final library = _FakeFoodLibrary(
        db,
        _stubAi(),
        (name, config) async =>
            _suggestion(name: name, calories: 460, fromLibrary: false),
      );
      final service = BarcodeFoodService(db, dio: dio, foodLibrary: library);

      final result = await service.lookup('6925303713208');
      expect(result.status, BarcodeLookupStatus.foundRemote);
      expect(result.product!.caloriesPer100g, 460);
      expect(result.product!.nutritionComplete, isTrue);
      expect(result.product!.source, 'ai');
      // 100克 must parse correctly (regression: trailing \b broke CJK units).
      expect(result.product!.defaultPortionGrams, 100);
      expect(result.product!.units.isNotEmpty, isTrue);
    });

    test(
      'does not report notFound when domestic catalog quota is exhausted',
      () async {
        final adapter = _StubAdapter((options) {
          if (options.uri.host == 'world.openfoodfacts.org') {
            return _jsonResponse({'status': 0}, statusCode: 404);
          }
          return _jsonResponse({
            'code': 4030,
            'msg': '今日匿名访问次数已用完，请登录或使用 API Key 继续查询。',
            'data': {'need_key': 1},
          }, statusCode: 429);
        });
        final dio = Dio()..httpClientAdapter = adapter;
        final service = BarcodeFoodService(db, dio: dio);

        final result = await service.lookup('6901668930109');
        expect(result.status, BarcodeLookupStatus.error);
        expect(result.errorMessage, isNotNull);
        expect(result.errorMessage, isNot(contains('未找到')));
      },
    );

    test('finds UPC-A product stored with leading zeros in OFF', () async {
      final requestedPaths = <String>[];
      final adapter = _StubAdapter((options) {
        requestedPaths.add(options.uri.path);
        if (options.uri.path.contains('0049000042566')) {
          return _jsonResponse({
            'status': 1,
            'product': {
              'product_name': 'Coca-Cola Zero Sugar',
              'brands': 'Coca-Cola',
              'nutriments': {'energy-kcal_100g': 1.0},
            },
          });
        }
        return _jsonResponse({'status': 0}, statusCode: 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = BarcodeFoodService(db, dio: dio);

      final result = await service.lookup('049000042566');
      expect(result.status, BarcodeLookupStatus.foundRemote);
      expect(requestedPaths.first, contains('049000042566'));
      expect(result.product!.caloriesPer100g, 1);
    });
  });
}

AiService _stubAi() => AiService();
