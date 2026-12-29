import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/online_food_search_service.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }
}

ResponseBody _json(Object data, {int status = 200}) => ResponseBody.fromString(
  jsonEncode(data),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

ResponseBody _html(String html, {int status = 200}) => ResponseBody.fromString(
  html,
  status,
  headers: {
    Headers.contentTypeHeader: ['text/html; charset=utf-8'],
  },
);

String _labelHtml({
  required String title,
  required String brand,
  String basis = '每100克',
  String energy = '160 kcal',
  String protein = '8 g',
  String fat = '5 g',
  String carbs = '12 g',
  String sodium = '300 mg',
}) {
  return '''
<html><body>
<div class="product_introduce">
<h1>$title</h1>
<p>品牌：$brand<br>净含量：250克<br></p>
</div>
<table>
<tr><th>项目</th><th>$basis</th></tr>
<tr><td>能量</td><td>$energy</td></tr>
<tr><td>蛋白质</td><td>$protein</td></tr>
<tr><td>脂肪</td><td>$fat</td></tr>
<tr><td>碳水化合物</td><td>$carbs</td></tr>
<tr><td>钠</td><td>$sodium</td></tr>
</table>
</body></html>''';
}

void main() {
  group('OnlineFoodSearchService', () {
    test(
      'parses China CDC detail tables and Open Food Facts, CDC first',
      () async {
        final adapter = _FakeAdapter((options) async {
          if (options.uri.host == 'nlc.chinanutri.cn') {
            if (options.method == 'POST') {
              return _json([
                {
                  'productName': '纯牛奶',
                  'unid': 'u1',
                  'barCode': '6900000000001',
                },
                {
                  'productName': '纯牛奶高钙',
                  'unid': 'u2',
                  'barCode': '6900000000002',
                },
                {'productName': '软抽纸巾', 'unid': 'u3'},
              ]);
            }
            if (options.uri.path.contains('u1.html')) {
              return _html(
                _labelHtml(title: '纯牛奶', brand: '伊利', energy: '272kJ'),
              );
            }
            // u2 has no detail nutrition -> skipped.
            return _html('<html><body>no table</body></html>');
          }
          return _json({
            'products': [
              {
                'code': '123',
                'product_name': 'Whole Milk',
                'product_name_zh': '纯牛奶',
                'brands': '蒙牛',
                'nutriments': {
                  'energy-kcal_100g': 65,
                  'proteins_100g': 3.2,
                  'fat_100g': 3.8,
                  'carbohydrates_100g': 4.8,
                  'sodium_100g': 0.05,
                },
              },
              // No calories / nutriments -> filtered out.
              {'code': '456', 'product_name': 'Empty Label', 'nutriments': {}},
            ],
          });
        });
        final dio = Dio(BaseOptions())..httpClientAdapter = adapter;
        final service = OnlineFoodSearchService(dio: dio);

        final result = await service.search('纯牛奶');

        expect(result.errorMessage, isNull);
        expect(result.items, hasLength(2));
        expect(result.items.first.source, 'cdc');
        expect(result.items.first.name, contains('纯牛奶'));
        expect(result.items.first.caloriesPer100g, closeTo(65, 0.2));
        expect(result.items.first.proteinPer100g, closeTo(8, 0.1));
        expect(result.items.first.sodiumPer100g, 300);
        expect(result.items.last.source, 'off');
        expect(result.items.last.sodiumPer100g, closeTo(50, 0.1));
      },
    );

    test('deduplicates brand + compact name across sources', () async {
      final adapter = _FakeAdapter((options) async {
        if (options.uri.host == 'nlc.chinanutri.cn') {
          if (options.method == 'POST') {
            return _json([
              {'productName': '燕麦奶', 'unid': 'u9'},
            ]);
          }
          return _html(
            _labelHtml(title: '燕麦奶', brand: 'OAT', energy: '50 kcal'),
          );
        }
        return _json({
          'products': [
            {
              'code': '1',
              'product_name': '燕麦奶',
              'brands': 'OAT',
              'nutriments': {'energy-kcal_100g': 52},
            },
          ],
        });
      });
      final dio = Dio(BaseOptions())..httpClientAdapter = adapter;
      final service = OnlineFoodSearchService(dio: dio);

      final result = await service.search('燕麦奶');
      expect(result.items, hasLength(1));
      expect(result.items.single.source, 'cdc');
    });

    test('scales per-serving CDC label tables to per 100g', () async {
      final adapter = _FakeAdapter((options) async {
        if (options.uri.host == 'nlc.chinanutri.cn') {
          if (options.method == 'POST') {
            return _json([
              {'productName': '威化饼干', 'unid': 'w1'},
            ]);
          }
          return _html(
            _labelHtml(
              title: '威化饼干',
              brand: '脆脆',
              basis: '每份（30克）',
              energy: '150 kcal',
              protein: '2 g',
            ),
          );
        }
        return _json({'products': []});
      });
      final dio = Dio(BaseOptions())..httpClientAdapter = adapter;
      final service = OnlineFoodSearchService(dio: dio);

      final result = await service.search('威化');
      expect(result.items, hasLength(1));
      expect(result.items.single.caloriesPer100g, closeTo(500, 0.5));
      expect(result.items.single.proteinPer100g, closeTo(6.7, 0.1));
    });

    test('returns friendly error when both sources time out', () async {
      final adapter = _FakeAdapter((options) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionTimeout,
        );
      });
      final dio = Dio(BaseOptions())..httpClientAdapter = adapter;
      final service = OnlineFoodSearchService(dio: dio);

      final result = await service.search('酸奶');
      expect(result.items, isEmpty);
      expect(result.failed, isTrue);
      expect(result.errorMessage, contains('超时'));
    });

    test('partial source failure still returns the surviving source', () async {
      final adapter = _FakeAdapter((options) async {
        if (options.uri.host == 'nlc.chinanutri.cn') {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        return _json({
          'products': [
            {
              'code': '77',
              'product_name': '无糖豆浆',
              'nutriments': {'energy-kcal_100g': 31, 'proteins_100g': 3.0},
            },
          ],
        });
      });
      final dio = Dio(BaseOptions())..httpClientAdapter = adapter;
      final service = OnlineFoodSearchService(dio: dio);

      final result = await service.search('豆浆');
      expect(result.items, hasLength(1));
      expect(result.errorMessage, isNull);
      expect(
        result.items.single.toAiFoodItem(250).calories,
        closeTo(77.5, 0.1),
      );
    });

    test('empty keyword or empty catalogs returns empty outcome', () async {
      final adapter = _FakeAdapter(
        (options) async =>
            options.method == 'POST' ? _json([]) : _json({'products': []}),
      );
      final dio = Dio(BaseOptions())..httpClientAdapter = adapter;
      final service = OnlineFoodSearchService(dio: dio);

      expect((await service.search('  ')).items, isEmpty);
      expect((await service.search('不存在的食品xyz')).items, isEmpty);
    });

    test('cloudSearchExtraBody only enables DashScope when opted in', () {
      const deepseek = AiConfig(
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-chat',
        apiKey: 'k',
        enabled: true,
        cloudEnableSearch: true,
      );
      const dash = AiConfig(
        baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
        model: 'qwen-plus',
        apiKey: 'k',
        enabled: true,
        cloudEnableSearch: true,
      );
      const dashOff = AiConfig(
        baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
        model: 'qwen-plus',
        apiKey: 'k',
        enabled: true,
      );

      expect(
        OnlineFoodSearchService.cloudSearchExtraBody(config: deepseek),
        isNull,
      );
      expect(OnlineFoodSearchService.cloudSearchExtraBody(config: dash), {
        'enable_search': true,
      });
      expect(
        OnlineFoodSearchService.cloudSearchExtraBody(config: dashOff),
        isNull,
      );
    });
  });
}
