import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/services/barcode_service.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

Dio _dioWith(ResponseBody Function(RequestOptions options) handler) {
  return Dio(BaseOptions(validateStatus: (_) => true))
    ..httpClientAdapter = _FakeAdapter(handler);
}

ResponseBody _json(Object data, [int status = 200]) {
  return ResponseBody.fromString(
    jsonEncode(data),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  group('parseProduct', () {
    test('reads nutrition, Chinese name, brand and quantity', () {
      final product = BarcodeService.parseProduct('6901234567890', {
        'product_name': 'Tomato Drink',
        'product_name_zh': '番茄汁',
        'brands': '轻卡农场',
        'quantity': '1.5kg',
        'categories_tags': ['en:beverages'],
        'nutriments': {
          'energy-kcal_100g': 32,
          'proteins_100g': 0.8,
          'fat_100g': 0.1,
          'carbohydrates_100g': 7.2,
          'salt_100g': 0.2,
        },
      });

      expect(product.barcode, '6901234567890');
      expect(product.name, '番茄汁');
      expect(product.brand, '轻卡农场');
      expect(product.caloriesPer100g, 32);
      expect(product.proteinPer100g, 0.8);
      expect(product.fatPer100g, 0.1);
      expect(product.carbsPer100g, 7.2);
      expect(product.sodiumPer100g, closeTo(80, 0.001));
      expect(product.quantityGrams, 1500);
      expect(product.defaultGrams, 1500);
      expect(product.category, '饮品');
    });

    test('falls back to kJ energy and sodium_100g', () {
      final product = BarcodeService.parseProduct('123', {
        'product_name': '饼干',
        'nutriments': {
          'energy-kj_100g': 2092,
          'proteins_100g': '6.5',
          'sodium_100g': 0.3,
        },
      });
      expect(product.caloriesPer100g, closeTo(500, 0.01));
      expect(product.proteinPer100g, 6.5);
      expect(product.sodiumPer100g, closeTo(300, 0.001));
      expect(product.defaultGrams, 100);
      expect(product.category, '零食');
    });

    test('rejects products without a usable name', () {
      expect(
        () => BarcodeService.parseProduct('123', {
          'nutriments': {'energy-kcal_100g': 100},
        }),
        throwsA(
          isA<BarcodeException>().having(
            (e) => e.message,
            'message',
            contains('没有名称'),
          ),
        ),
      );
    });
  });

  group('parseQuantityGrams', () {
    test('parses common quantity formats', () {
      expect(BarcodeService.parseQuantityGrams('500 g'), 500);
      expect(BarcodeService.parseQuantityGrams('1.5 kg'), 1500);
      expect(BarcodeService.parseQuantityGrams('330ml'), 330);
      expect(BarcodeService.parseQuantityGrams('2L'), 2000);
      expect(BarcodeService.parseQuantityGrams('约 250 克'), 250);
      expect(BarcodeService.parseQuantityGrams(''), isNull);
      expect(BarcodeService.parseQuantityGrams('一袋'), isNull);
    });
  });

  group('lookup', () {
    test(
      'requests the v2 endpoint with fields and parses the product',
      () async {
        RequestOptions? captured;
        final dio = _dioWith((options) {
          captured = options;
          return _json({
            'status': 1,
            'product': {
              'product_name': '燕麦奶',
              'brands': 'Oatly',
              'nutriments': {'energy-kcal_100g': 46},
            },
          });
        });
        final product = await BarcodeService(dio: dio).lookup('6901234567890');

        expect(
          captured!.uri.toString(),
          contains('/api/v2/product/6901234567890.json'),
        );
        expect(captured!.queryParameters['fields'], contains('nutriments'));
        expect(product.name, '燕麦奶');
        expect(product.caloriesPer100g, 46);
      },
    );

    test('throws a readable error when the barcode is unknown', () async {
      final dio = _dioWith((_) => _json({'status': 0}));
      expect(
        () => BarcodeService(dio: dio).lookup('000'),
        throwsA(
          isA<BarcodeException>().having(
            (e) => e.message,
            'message',
            'Open Food Facts 没有收录这个条码',
          ),
        ),
      );
    });

    test('maps 404 and network failures to readable messages', () async {
      final notFound = _dioWith((_) => _json({'status': 0}, 404));
      expect(
        () => BarcodeService(dio: notFound).lookup('000'),
        throwsA(
          isA<BarcodeException>().having(
            (e) => e.message,
            'message',
            contains('没有收录'),
          ),
        ),
      );

      final offline = _dioWith((options) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      });
      expect(
        () => BarcodeService(dio: offline).lookup('690'),
        throwsA(
          isA<BarcodeException>().having(
            (e) => e.message,
            'message',
            contains('无法连接 Open Food Facts'),
          ),
        ),
      );
    });
  });
}
