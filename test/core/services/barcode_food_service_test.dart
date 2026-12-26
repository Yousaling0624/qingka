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

ResponseBody _textResponse(String body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    body,
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['text/html; charset=utf-8'],
    },
  );
}

ResponseBody _offNotFound() => _jsonResponse({'status': 0}, statusCode: 404);

ResponseBody _emptyLabelSearch() => _textResponse('[]');

ResponseBody _traceMiss() => _textResponse(
  jsonEncode({'status': 200, 'msg': '获取成功', 'data': null, 'success': true}),
);

const _mizoneDetailHtml = '''
<html><body>
<div class="product_introduce">
  <h1>脉动桃子口味维生素饮料</h1>
  <p>
    生产厂家：四川达能食品饮料有限公司<br>
    品牌：脉动<br>
    食物类别：饮料和冷饮类-其它<br>
    配料：水、白砂糖、果葡糖浆、苹果汁、食用香精<br>
    净含量：600毫升<br>
    条形码/识别码：6902538005141<br>
    产地：四川省成都市
  </p>
</div>
<div class="nutritionbox"><div class="nutrition">
<table width="628" cellpadding="0" cellspacing="0">
  <tr><td>项目</td><td>每100毫升</td><td>营养素参考值%</td><td>同类排名</td></tr>
  <tr><td>能量</td><td>83kJ</td><td>1%</td><td>31</td></tr>
  <tr><td>蛋白质</td><td>0.0g</td><td>0%</td><td></td></tr>
  <tr><td>脂肪</td><td>0.0g</td><td>0%</td><td></td></tr>
  <tr><td>碳水化合物</td><td>4.9g</td><td>2%</td><td>29</td></tr>
  <tr><td>钠</td><td>0mg</td><td>0%</td><td></td></tr>
  <tr><td>维生素C</td><td>20.0mg</td><td>20%</td><td>1</td></tr>
</table>
</div></div>
</body></html>
''';

const _laysDetailHtml = '''
<html><body>
<div class="product_introduce">
  <h1>乐事薯片（翡翠黄瓜味）</h1>
  <p>
    生产厂家：百事食品（中国）有限公司<br>
    品牌：乐事<br>
    食物类别：休闲食品-膨化食品--薯片/薯条<br>
    净含量：104克<br>
    条形码/识别码：6924743915848<br>
    产地：北京市
  </p>
</div>
<div class="nutritionbox"><div class="nutrition">
<table width="628">
  <tr><td>项目</td><td>每份（30克）</td><td>营养素参考值%</td><td>同类排名</td></tr>
  <tr><td>能量</td><td>678kJ</td><td>8%</td><td>343</td></tr>
  <tr><td>蛋白质</td><td>1.4g</td><td>2%</td><td>376</td></tr>
  <tr><td>脂肪</td><td>9.8g</td><td>16%</td><td>354</td></tr>
  <tr><td>饱和脂肪</td><td>5.0g</td><td>25%</td><td>53</td></tr>
  <tr><td>碳水化合物</td><td>16.8g</td><td>6%</td><td>338</td></tr>
  <tr><td>糖</td><td>2.5g</td><td>0%</td><td>49</td></tr>
  <tr><td>钠</td><td>148mg</td><td>7%</td><td>380</td></tr>
  <tr><td>膳食纤维</td><td>0.8g</td><td>3%</td><td>36</td></tr>
</table>
</div></div>
</body></html>
''';

const _traceTianjifeng = {
  'status': 200,
  'msg': '获取成功',
  'data': {
    'codeSource': 'china',
    'showStatus': '1',
    'showStatusInfo': '经查，该商品条码已在中国物品编码中心注册，编码信息已按规定通报',
    'firmStatus': '有效',
    'productBo': {
      'firmName': '湖南润之源食品饮料有限公司',
      'productCode': '06978193750023',
      'itemName': '天然水',
      'brandName': '天际峰',
      'itemSpecification': '550毫升',
      'netContent': '550',
      'netContentUnit': '毫升',
      'have': true,
    },
    'resultProductCode': '06978193750023',
  },
  'success': true,
};

const _traceFirmOnly = {
  'status': 200,
  'msg': '获取成功',
  'data': {
    'codeSource': 'china',
    'showStatus': 'T1',
    'firmStatus': '有效',
    'productBo': {
      'firmName': '百事食品(中国)有限公司',
      'productCode': '06924743915848',
      'active': '0',
      'have': true,
    },
    'resultProductCode': '06924743915848',
  },
  'success': true,
};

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

/// Minimal China CDC label detail page with a configurable table header and
/// energy row, for basis/unit parsing tests.
String _labelTableHtml({
  required String header,
  required String energyCell,
  String energyLabel = '能量',
}) =>
    '''
<html><body>
<div class="product_introduce">
  <h1>测试零食</h1>
  <p>品牌：测试<br>净含量：100克<br></p>
</div>
<div class="nutritionbox"><table>
  <tr><td>项目</td><td>$header</td><td>营养素参考值%</td></tr>
  <tr><td>$energyLabel</td><td>$energyCell</td><td>8%</td></tr>
  <tr><td>蛋白质</td><td>1.4g</td><td>2%</td></tr>
</table></div>
</body></html>
''';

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

  group('China CDC nutrition label database parsing', () {
    test('picks only the exact barcode match from fuzzy search results', () {
      final list = [
        {'unid': 'A', 'productName': '别的商品', 'barCode': '6902538005142'},
        {'unid': 'B', 'productName': '脉动桃子口味维生素饮料', 'barCode': '6902538005141'},
      ];
      expect(
        BarcodeFoodService.pickChinaLabelHit('6902538005141', list)?['unid'],
        'B',
      );
      expect(
        BarcodeFoodService.pickChinaLabelHit('6900000000001', list),
        isNull,
      );
      expect(
        BarcodeFoodService.pickChinaLabelHit('6902538005141', 'oops'),
        isNull,
      );
      expect(
        BarcodeFoodService.pickChinaLabelHit('6902538005141', const []),
        isNull,
      );
    });

    test('parses per-100ml label table and beverage portion', () {
      final product = BarcodeFoodService.parseChinaLabelDetail(
        barcode: '6902538005141',
        fallbackName: '脉动',
        html: _mizoneDetailHtml,
      );

      expect(product.name, '脉动桃子口味维生素饮料');
      expect(product.brand, '脉动');
      expect(product.category, '饮品');
      expect(product.caloriesPer100g, closeTo(19.8, 0.05));
      expect(product.proteinPer100g, 0);
      expect(product.fatPer100g, 0);
      expect(product.carbsPer100g, 4.9);
      expect(product.sodiumPer100g, 0);
      expect(product.nutritionComplete, isTrue);
      expect(product.defaultPortionGrams, 600);
      expect(product.portionLabel, '1瓶');
      expect(product.units.single.label, '瓶');
      expect(product.units.single.grams, 600);
    });

    test('scales a per-serving label table (每份 30克) to per 100g', () {
      final product = BarcodeFoodService.parseChinaLabelDetail(
        barcode: '6924743915848',
        fallbackName: '乐事薯片',
        html: _laysDetailHtml,
      );

      expect(product.name, '乐事薯片（翡翠黄瓜味）');
      expect(product.brand, '乐事');
      expect(product.category, '零食');
      expect(product.caloriesPer100g, closeTo(540.2, 0.3));
      expect(product.proteinPer100g, closeTo(4.7, 0.05));
      expect(product.fatPer100g, closeTo(32.7, 0.05));
      expect(product.carbsPer100g, closeTo(56, 0.05));
      expect(product.sodiumPer100g, closeTo(493.3, 0.1));
      expect(product.nutritionComplete, isTrue);
      expect(product.defaultPortionGrams, 104);
      expect(product.portionLabel, '1份');
    });

    test('reads serving basis from counted or approximate headers', () {
      const cases = {
        '每1份（30克）': 30.0,
        '每2片（20克）': 20.0,
        '每份（约30克）': 30.0,
        '每 1 袋（25g）': 25.0,
      };
      for (final entry in cases.entries) {
        final product = BarcodeFoodService.parseChinaLabelDetail(
          barcode: '6924743915848',
          fallbackName: '测试零食',
          html: _labelTableHtml(header: entry.key, energyCell: '678kJ'),
        );
        expect(product.nutritionComplete, isTrue, reason: entry.key);
        expect(
          product.caloriesPer100g,
          closeTo(678 / 4.184 * 100 / entry.value, 0.3),
          reason: entry.key,
        );
        expect(
          product.proteinPer100g,
          closeTo(1.4 * 100 / entry.value, 0.05),
          reason: entry.key,
        );
      }
    });

    test('prefers the kcal figure when energy lists kJ and kcal', () {
      const per100g = {
        ('能量', '678kJ（162kcal）'): 162.0,
        ('能量', '162 kcal / 678 kJ'): 162.0,
        ('能量', '678千焦（162千卡）'): 162.0,
        ('能量', '千卡 162'): 162.0,
        ('能量（千卡）', '162'): 162.0,
        ('能量（kJ）', '678'): 162.0,
        // A bare number without a kcal hint still defaults to kJ.
        ('能量', '678'): 162.0,
        ('能量', '162'): 162.0 / 4.184,
      };
      for (final entry in per100g.entries) {
        final product = BarcodeFoodService.parseChinaLabelDetail(
          barcode: '6924743915848',
          fallbackName: '测试零食',
          html: _labelTableHtml(
            header: '每100克',
            energyLabel: entry.key.$1,
            energyCell: entry.key.$2,
          ),
        );
        expect(
          product.caloriesPer100g,
          closeTo(entry.value, 0.05),
          reason: '${entry.key.$1}: ${entry.key.$2}',
        );
      }
    });

    test('keeps the name and marks nutrition incomplete without a table', () {
      final product = BarcodeFoodService.parseChinaLabelDetail(
        barcode: '6921168509256',
        fallbackName: '农夫山泉',
        html:
            '<html><body><div class="product_introduce">'
            '<h1>农夫山泉</h1><p>品牌：农夫山泉<br>净含量：550毫升<br></p>'
            '</div></body></html>',
      );

      expect(product.name, '农夫山泉');
      expect(product.category, '饮品');
      expect(product.defaultPortionGrams, 550);
      expect(product.nutritionComplete, isFalse);
    });
  });

  group('China traceability platform parsing', () {
    test('parses brand, item name and specification for a 697 code', () {
      final product = BarcodeFoodService.parseChinaTraceProduct(
        '6978193750023',
        _traceTianjifeng,
      );

      expect(product, isNotNull);
      expect(product!.name, '天际峰 天然水');
      expect(product.brand, '天际峰');
      expect(product.category, '饮品');
      expect(product.defaultPortionGrams, 550);
      expect(product.portionLabel, '1瓶');
      expect(product.nutritionComplete, isFalse);
    });

    test('treats a manufacturer-only entry as a miss', () {
      expect(
        BarcodeFoodService.parseChinaTraceProduct(
          '6924743915848',
          _traceFirmOnly,
        ),
        isNull,
      );
      expect(
        BarcodeFoodService.parseChinaTraceProduct('6900000000001', const {
          'status': 200,
          'data': null,
          'success': true,
        }),
        isNull,
      );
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

    test(
      'reuses a same-name food and keeps the barcode mapping offline',
      () async {
        await db.addCustomFood(
          FoodsCompanion.insert(
            id: 'custom-coke',
            name: '可口可乐 零度可乐',
            category: '饮品',
            caloriesPer100g: 0,
            proteinPer100g: 0,
            fatPer100g: 0,
            carbsPer100g: 0,
            sodiumPer100g: 12,
            source: const Value('custom'),
            isCustom: const Value(true),
          ),
        );
        final adapter = _StubAdapter(
          (_) => _jsonResponse({
            'status': 1,
            'product': {
              'product_name_zh': '零度可乐',
              'brands': '可口可乐',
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

        final lookup = await service.lookup('6901939621257');
        expect(lookup.status, BarcodeLookupStatus.foundRemote);
        final saved = await service.saveToLibrary(lookup.product!);
        expect(saved.id, 'custom-coke');
        expect(await db.select(db.foods).get(), hasLength(1));

        final restarted = BarcodeFoodService(db, dio: dio);
        final second = await restarted.lookup('6901939621257');
        expect(second.status, BarcodeLookupStatus.foundLocal);
        expect(second.product?.existingFood?.id, 'custom-coke');
        expect(adapter.calls, 1);
      },
    );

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

    test('falls back to the traceability platform and enriches nutrition from the local library', () async {
      final adapter = _StubAdapter((options) {
        if (options.uri.host == 'world.openfoodfacts.org') {
          return _offNotFound();
        }
        if (options.uri.host == 'nlc.chinanutri.cn') {
          return _emptyLabelSearch();
        }
        if (options.uri.host == 'webapp.chinatrace.org') {
          return _textResponse(
            jsonEncode({
              'status': 200,
              'msg': '获取成功',
              'data': {
                'showStatus': '1',
                'productBo': {
                  'itemName': '维生素饮料（桃子口味）',
                  'brandName': '脉动',
                  'itemSpecification': '600ml',
                },
              },
              'success': true,
            }),
          );
        }
        throw StateError('unexpected host ${options.uri.host}');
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
      expect(product.name, '脉动 维生素饮料（桃子口味）');
      expect(product.caloriesPer100g, 20);
      expect(product.nutritionComplete, isTrue);
      expect(product.source, 'chain');
      // 600ml spec from the package is preserved rather than replaced by 30g.
      expect(product.defaultPortionGrams, 600);
      expect(library.calls, 1);
      expect(adapter.calls, 3); // OFF + label DB + traceability platform
    });

    test(
      'uses per-100g nutrition from the China CDC label database detail page',
      () async {
        final adapter = _StubAdapter((options) {
          if (options.uri.host == 'world.openfoodfacts.org') {
            return _offNotFound();
          }
          if (options.uri.host == 'nlc.chinanutri.cn') {
            if (options.method == 'POST') {
              return _textResponse(
                jsonEncode([
                  {
                    'unid': 'UNID-MIZONE',
                    'productName': '脉动桃子口味维生素饮料',
                    'url': '',
                    'barCode': '6902538005141',
                  },
                ]),
              );
            }
            expect(options.uri.path, '/food/UNID-MIZONE.html');
            return _textResponse(_mizoneDetailHtml);
          }
          throw StateError('traceability platform should not be queried');
        });
        final dio = Dio()..httpClientAdapter = adapter;
        final library = _FakeFoodLibrary(
          db,
          _stubAi(),
          (name, config) async => fail('library should not be needed'),
        );
        final service = BarcodeFoodService(db, dio: dio, foodLibrary: library);

        final result = await service.lookup('6902538005141');
        expect(result.status, BarcodeLookupStatus.foundRemote);
        final product = result.product!;
        expect(product.name, '脉动桃子口味维生素饮料');
        expect(product.caloriesPer100g, closeTo(19.8, 0.05));
        expect(product.carbsPer100g, 4.9);
        expect(product.nutritionComplete, isTrue);
        expect(product.source, 'barcode');
        expect(product.defaultPortionGrams, 600);
        expect(library.calls, 0);
        expect(adapter.calls, 3); // OFF + label DB search + detail page
      },
    );

    test('keeps the label database name when its detail page is missing and other catalogs miss', () async {
      final adapter = _StubAdapter((options) {
        if (options.uri.host == 'world.openfoodfacts.org') {
          return _offNotFound();
        }
        if (options.uri.host == 'nlc.chinanutri.cn') {
          if (options.method == 'POST') {
            return _textResponse(
              jsonEncode([
                {
                  'unid': 'UNID-NONGFU',
                  'productName': '农夫山泉',
                  'url': '',
                  'barCode': '6921168509256',
                },
              ]),
            );
          }
          return _textResponse('Not Found', statusCode: 404);
        }
        if (options.uri.host == 'webapp.chinatrace.org') {
          return _traceMiss();
        }
        throw StateError('unexpected host ${options.uri.host}');
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = BarcodeFoodService(db, dio: dio);

      final result = await service.lookup('6921168509256');
      expect(result.status, BarcodeLookupStatus.foundRemote);
      final product = result.product!;
      expect(product.name, '农夫山泉');
      expect(product.category, '饮品');
      expect(product.nutritionComplete, isFalse);
      expect(adapter.calls, 4); // OFF + search + detail + trace
    });

    test('continues to the traceability platform when the label database is unreachable', () async {
      final adapter = _StubAdapter((options) {
        if (options.uri.host == 'world.openfoodfacts.org') {
          return _offNotFound();
        }
        if (options.uri.host == 'nlc.chinanutri.cn') {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        if (options.uri.host == 'webapp.chinatrace.org') {
          expect(options.uri.queryParameters['productCode'], '6978193750023');
          return _textResponse(jsonEncode(_traceTianjifeng));
        }
        throw StateError('unexpected host ${options.uri.host}');
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final library = _FakeFoodLibrary(
        db,
        _stubAi(),
        (name, config) async => fail('plain water needs no estimate'),
      );
      final service = BarcodeFoodService(db, dio: dio, foodLibrary: library);

      final result = await service.lookup('6978193750023');
      expect(result.status, BarcodeLookupStatus.foundRemote);
      final product = result.product!;
      expect(product.name, '天际峰 天然水');
      expect(product.brand, '天际峰');
      expect(product.category, '饮品');
      expect(product.caloriesPer100g, 0);
      expect(product.nutritionComplete, isTrue);
      expect(product.defaultPortionGrams, 550);
      expect(product.portionLabel, '1瓶');
      expect(product.source, 'barcode');
      expect(library.calls, 0);
      expect(adapter.calls, 3);
    });

    test('returns notFound (not a quota error) when every catalog answers but misses', () async {
      final adapter = _StubAdapter((options) {
        if (options.uri.host == 'world.openfoodfacts.org') {
          return _offNotFound();
        }
        if (options.uri.host == 'nlc.chinanutri.cn') {
          return _emptyLabelSearch();
        }
        if (options.uri.host == 'webapp.chinatrace.org') {
          return _traceMiss();
        }
        throw StateError('unexpected host ${options.uri.host}');
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = BarcodeFoodService(db, dio: dio);

      final result = await service.lookup('6901668930109');
      expect(result.status, BarcodeLookupStatus.notFound);
      expect(result.errorMessage, isNull);
      expect(adapter.calls, 3);
    });

    test(
      'returns a network error only when every catalog is unreachable',
      () async {
        final adapter = _StubAdapter((options) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        });
        final dio = Dio()..httpClientAdapter = adapter;
        final service = BarcodeFoodService(db, dio: dio);

        final result = await service.lookup('6901668930109');
        expect(result.status, BarcodeLookupStatus.error);
        expect(result.errorMessage, contains('网络异常'));
        expect(result.errorMessage, isNot(contains('。。')));
      },
    );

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
