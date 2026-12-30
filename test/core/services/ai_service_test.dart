import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/food_units.dart';
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/ai_prompts.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/local_model_runtime.dart';
import 'package:qingka/core/services/local_model_service.dart';

import '../../support/local_model_fakes.dart';

class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter(this.onRequest);

  final Future<ResponseBody> Function(RequestOptions options) onRequest;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return onRequest(options);
  }

  @override
  void close({bool force = false}) {}
}

Dio _fakeDio(_FakeHttpAdapter adapter) => Dio()..httpClientAdapter = adapter;

ResponseBody _jsonBody(Map<String, dynamic> body, int status) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

ResponseBody _chatBody(String content) => _jsonBody({
  'choices': [
    {
      'message': {'content': content},
    },
  ],
}, 200);

ResponseBody _errorBody(int status, String message) => _jsonBody({
  'error': {'message': message},
}, status);

void main() {
  group('normalizeAiBaseUrl', () {
    test('keeps empty input empty', () {
      expect(normalizeAiBaseUrl(''), '');
      expect(normalizeAiBaseUrl('   '), '');
    });

    test('appends /v1 to a bare host', () {
      expect(
        normalizeAiBaseUrl('https://api.deepseek.com'),
        'https://api.deepseek.com/v1',
      );
    });

    test('drops trailing slashes', () {
      expect(
        normalizeAiBaseUrl('https://api.deepseek.com/v1/'),
        'https://api.deepseek.com/v1',
      );
      expect(
        normalizeAiBaseUrl(' https://api.deepseek.com/api/ '),
        'https://api.deepseek.com/api/v1',
      );
    });

    test('collapses repeated trailing /v1 segments', () {
      expect(
        normalizeAiBaseUrl('https://host/api/v1/v1'),
        'https://host/api/v1',
      );
      expect(normalizeAiBaseUrl('https://host/v1/v1/v1'), 'https://host/v1');
    });

    test('appends /v1 to a custom path', () {
      expect(normalizeAiBaseUrl('https://host/api'), 'https://host/api/v1');
    });

    test('preserves the port', () {
      expect(normalizeAiBaseUrl('https://host:8443'), 'https://host:8443/v1');
      expect(
        normalizeAiBaseUrl('https://host:8443/v1/'),
        'https://host:8443/v1',
      );
    });

    test('drops query and fragment', () {
      expect(
        normalizeAiBaseUrl('https://host/v1?foo=bar#section'),
        'https://host/v1',
      );
    });

    test('returns values without a host unchanged', () {
      expect(normalizeAiBaseUrl('not a url'), 'not a url');
      expect(normalizeAiBaseUrl('https://'), 'https://');
    });
  });

  group('parseModelIds', () {
    test('reads ids and keeps first-seen order', () {
      final data = jsonDecode(
        '{"data":[{"id":"alpha"},{"id":"beta"},{"id":"alpha"}]}',
      );
      expect(AiService.parseModelIds(data), ['alpha', 'beta']);
    });

    test('accepts an empty list', () {
      expect(AiService.parseModelIds({'data': []}), isEmpty);
    });

    test('rejects malformed payloads', () {
      const invalid = <dynamic>[
        null,
        <dynamic>[],
        <String, dynamic>{},
        {'data': 'nope'},
        {
          'data': [
            {'name': 'missing-id'},
          ],
        },
        {
          'data': [
            {'id': 42},
          ],
        },
      ];
      for (final data in invalid) {
        expect(
          () => AiService.parseModelIds(data),
          throwsA(
            isA<AiException>().having(
              (e) => e.message,
              'message',
              '模型列表返回格式不正确',
            ),
          ),
        );
      }
    });
  });

  group('filterChatModels', () {
    test('drops non-chat endpoints case-insensitively', () {
      const ids = <String>[
        'deepseek-chat',
        'text-embedding-3-small',
        'whisper-1',
        'tts-1',
        'omni-moderation-latest',
        'gpt-image-1',
        'dall-e-3',
        'gpt-4o-audio-preview',
        'gpt-4o-transcribe',
        'gpt-4o-realtime-preview',
        'Embedding-Model',
        'my-custom-model',
      ];
      expect(AiService.filterChatModels(ids), [
        'deepseek-chat',
        'my-custom-model',
      ]);
    });

    test('keeps unknown models and empty input', () {
      expect(AiService.filterChatModels(['foo', 'bar']), ['foo', 'bar']);
      expect(AiService.filterChatModels([]), isEmpty);
    });
  });

  group('parseFoodEstimate', () {
    test(
      'parses fenced JSON and normalizes nutrition to the asked portion',
      () {
        const content = '''```json
{"name":"番茄鱼片","category":"水产","grams":200,"calories":240,"protein_g":20,"fat_g":10,"carbs_g":12,"sodium_mg":600,"confidence":0.7,"assumptions":["按家常做法估算"]}
```''';

        final item = AiService.parseFoodEstimate(
          content,
          fallbackName: '番茄鱼',
          fallbackGrams: 100,
        );

        expect(item.name, '番茄鱼片');
        expect(item.grams, 100);
        expect(item.calories, closeTo(120, 0.001));
        expect(item.proteinG, closeTo(10, 0.001));
        expect(item.fatG, closeTo(5, 0.001));
        expect(item.carbsG, closeTo(6, 0.001));
        expect(item.sodiumMg, closeTo(300, 0.001));
        expect(item.category, '水产');
        expect(item.confidence, 0.7);
        expect(item.assumptions, ['按家常做法估算']);
      },
    );

    test('falls back to the typed name and portion when fields are missing', () {
      const content =
          '{"calories":180,"protein_g":12,"fat_g":6,"carbs_g":20,"sodium_mg":400}';

      final item = AiService.parseFoodEstimate(
        content,
        fallbackName: '自定义菜',
        fallbackGrams: 150,
      );

      expect(item.name, '自定义菜');
      expect(item.grams, 150);
      expect(item.calories, 180);
      expect(item.category, isNull);
    });

    test('clamps nutrition and confidence into safe ranges', () {
      const content =
          '{"name":"超辣火锅","category":"菜品","grams":100,"calories":99999,'
          '"protein_g":-5,"fat_g":800,"carbs_g":1000,"sodium_mg":999999,'
          '"confidence":3}';

      final item = AiService.parseFoodEstimate(
        content,
        fallbackName: '火锅',
        fallbackGrams: 100,
      );

      expect(item.calories, 5000);
      expect(item.proteinG, 0);
      expect(item.fatG, 500);
      expect(item.carbsG, 500);
      expect(item.sodiumMg, 20000);
      expect(item.confidence, 1);
    });

    test('rejects malformed content or a missing calorie value', () {
      expect(
        () => AiService.parseFoodEstimate(
          '不是 JSON',
          fallbackName: '米饭',
          fallbackGrams: 100,
        ),
        throwsA(isA<AiException>()),
      );
      expect(
        () => AiService.parseFoodEstimate(
          '{"protein_g":5}',
          fallbackName: '米饭',
          fallbackGrams: 100,
        ),
        throwsA(isA<AiException>()),
      );
    });
  });

  group('parseFoodProfile', () {
    test('reads typical serving grams, units and per-100g values', () {
      const content = '''```json
{"name":"小笼汤包","category":"主食","grams":25,"portion_label":"1个","units":[{"label":"个","grams":25},{"label":"笼","grams":200}],"calories":55,"protein_g":3,"fat_g":2.5,"carbs_g":5,"sodium_mg":120,"confidence":0.7,"assumptions":["按常见小笼包大小估算"]}
```''';

      final profile = AiService.parseFoodProfile(content, fallbackName: '汤包');

      expect(profile.name, '小笼汤包');
      expect(profile.grams, 25);
      expect(profile.calories, 55);
      expect(profile.caloriesPer100g, closeTo(220, 0.001));
      expect(profile.proteinPer100g, closeTo(12, 0.001));
      expect(profile.category, '主食');
      expect(profile.portionLabel, '1个');
      expect(profile.units, const [
        FoodUnit(label: '个', grams: 25),
        FoodUnit(label: '笼', grams: 200),
      ]);
      expect(profile.confidence, 0.7);
    });

    test('normalizes nutrition to the first unit and tolerates bad units', () {
      const content =
          '{"name":"包子","grams":100,"units":[{"label":"个","grams":50},'
          '{"label":"","grams":10},{"label":"个","grams":80},'
          '{"label":"笼","grams":0}],"calories":220,"protein_g":8}';

      final profile = AiService.parseFoodProfile(content, fallbackName: '包子');

      expect(profile.grams, 50);
      expect(profile.calories, closeTo(110, 0.001));
      expect(profile.proteinG, closeTo(4, 0.001));
      expect(profile.units, const [FoodUnit(label: '个', grams: 50)]);
      expect(profile.portionLabel, '1个');
    });

    test(
      'falls back to grams when units are absent and rejects zero calories',
      () {
        final profile = AiService.parseFoodProfile(
          '{"name":"炒青菜","grams":200,"calories":120}',
          fallbackName: '青菜',
        );
        expect(profile.grams, 200);
        expect(profile.units, isEmpty);
        expect(profile.portionLabel, '1 份');

        // A legacy serving label such as "1盘" still yields a usable unit.
        final labeled = AiService.parseFoodProfile(
          '{"name":"炒青菜","grams":200,"calories":120,"portion_label":"1盘"}',
          fallbackName: '青菜',
        );
        expect(labeled.units, const [FoodUnit(label: '盘', grams: 200)]);
        expect(labeled.portionLabel, '1盘');

        expect(
          () => AiService.parseFoodProfile(
            '{"name":"未知","calories":0}',
            fallbackName: '未知',
          ),
          throwsA(isA<AiException>()),
        );
      },
    );
  });

  group('parseDescribeResult', () {
    test('parses fenced JSON with portions, meal slot and reply', () {
      const content = '''```json
{"items":[{"name":"米饭","quantity":2,"unit":"碗","grams":300,"calories":348,"protein_g":7.8,"fat_g":0.9,"carbs_g":77.7,"sodium_mg":6,"category":"主食","confidence":0.85,"assumptions":["按一碗150g估算"]}],"meal_type":"lunch","reply":"已记下 2 碗米饭。","note":"备注"}
```''';

      final result = AiService.parseDescribeResult(content);

      expect(result.items, hasLength(1));
      final item = result.items.single;
      expect(item.name, '米饭');
      expect(item.quantity, 2);
      expect(item.unit, '碗');
      expect(item.grams, 300);
      expect(item.calories, 348);
      expect(item.proteinG, 7.8);
      expect(item.fatG, 0.9);
      expect(item.carbsG, 77.7);
      expect(item.sodiumMg, 6);
      expect(item.category, '主食');
      expect(item.confidence, 0.85);
      expect(item.assumptions, ['按一碗150g估算']);
      expect(item.fromLibrary, isFalse);
      expect(result.mealType, 'lunch');
      expect(result.reply, '已记下 2 碗米饭。');
      expect(result.note, '备注');
      expect(result.mock, isFalse);
      expect(result.totalCalories, 348);
    });

    test('drops a quantity without a unit and clamps unsafe values', () {
      const content =
          '{"items":[{"name":"米饭","quantity":2,"grams":99999,"calories":99999,'
          '"protein_g":-1,"fat_g":900,"carbs_g":900,"sodium_mg":999999,'
          '"confidence":3},{"name":"  ","grams":100,"calories":100}],'
          '"meal_type":"brunch","reply":" "}';

      final result = AiService.parseDescribeResult(content);

      expect(result.items, hasLength(1));
      final item = result.items.single;
      expect(item.quantity, isNull);
      expect(item.unit, isNull);
      expect(item.grams, 3000);
      expect(item.calories, 5000);
      expect(item.proteinG, 0);
      expect(item.fatG, 500);
      expect(item.carbsG, 500);
      expect(item.sodiumMg, 20000);
      expect(item.confidence, 1);
      expect(result.mealType, isNull);
      expect(result.reply, isNull);
      expect(result.note, isNull);
    });

    test('clamps an oversized quantity and clamps grams to at least 1', () {
      const content =
          '{"items":[{"name":"小番茄","quantity":500,"unit":"个","grams":0,'
          '"calories":5}]}';

      final result = AiService.parseDescribeResult(content);

      final item = result.items.single;
      expect(item.quantity, 100);
      expect(item.unit, '个');
      expect(item.grams, 1);
    });

    test('accepts an empty list when the reply explains it', () {
      final result = AiService.parseDescribeResult(
        '{"items":[],"reply":"没有听出食物，可以换个说法。"}',
      );

      expect(result.items, isEmpty);
      expect(result.reply, '没有听出食物，可以换个说法。');
    });

    test('rejects malformed payloads instead of wiping the draft', () {
      const invalid = [
        '不是 JSON',
        '{"reply":"hi"}',
        '{"items":"nope","reply":"hi"}',
        '{"items":[]}',
      ];
      for (final content in invalid) {
        expect(
          () => AiService.parseDescribeResult(content),
          throwsA(isA<AiException>()),
        );
      }
    });
  });

  group('describeMeal', () {
    const noKey = AiConfig(
      baseUrl: 'https://example.com/v1',
      model: 'test-model',
      apiKey: '',
      enabled: true,
    );

    test('returns the demo parse without an API key', () async {
      final result = await AiService().describeMeal(
        message: '两碗米饭',
        draft: const [],
        config: noKey,
      );

      expect(result.mock, isTrue);
      expect(result.items, isNotEmpty);
      expect(result.items.first.name, '米饭');
      expect(result.reply, isNotEmpty);
    });

    test('rejects empty messages and disabled AI', () async {
      await expectLater(
        AiService().describeMeal(
          message: '   ',
          draft: const [],
          config: noKey,
        ),
        throwsA(isA<AiException>()),
      );
      await expectLater(
        AiService().describeMeal(
          message: '米饭',
          draft: const [],
          config: noKey.copyWith(enabled: false),
        ),
        throwsA(isA<AiException>()),
      );
    });
  });

  group('parseNutritionLabel', () {
    test('converts kJ to kcal and fills per-serving values from units', () {
      const content =
          '{"name":"苏打饼干","category":"零食","serving_grams":30,'
          '"serving_label":"1小包","units":[{"label":"包","grams":30}],'
          '"energy_kj":2000,"protein_g":8,"fat_g":20,"carbs_g":60,'
          '"sodium_mg":400,"confidence":0.8,"assumptions":["按每100g换算"]}';

      final estimate = AiService.parseNutritionLabel(content, local: true);

      const expectedKcal = 2000 / 4.184;
      expect(estimate.name, '苏打饼干');
      expect(estimate.grams, 30);
      expect(estimate.portionLabel, '1小包');
      expect(estimate.units, const [FoodUnit(label: '包', grams: 30)]);
      expect(estimate.caloriesPer100g, closeTo(expectedKcal, 0.001));
      expect(estimate.calories, closeTo(expectedKcal * 0.3, 0.001));
      expect(estimate.proteinPer100g, closeTo(8, 0.001));
      expect(estimate.fatPer100g, closeTo(20, 0.001));
      expect(estimate.carbsPer100g, closeTo(60, 0.001));
      expect(estimate.sodiumPer100g, closeTo(400, 0.001));
      expect(estimate.confidence, 0.8);
      expect(estimate.assumptions, ['按每100g换算']);
      expect(estimate.local, isTrue);
    });

    test('defaults to 100g when no serving is given', () {
      final estimate = AiService.parseNutritionLabel(
        '{"calories":500,"protein_g":5,"fat_g":20,"carbs_g":60}',
      );

      expect(estimate.name, '包装食品');
      expect(estimate.grams, 100);
      expect(estimate.portionLabel, '100 g');
      expect(estimate.units, isEmpty);
      expect(estimate.calories, 500);
      expect(estimate.caloriesPer100g, 500);
      expect(estimate.category, isNull);
      expect(estimate.local, isFalse);
    });

    test('uses the first unit as serving and falls back to 1份', () {
      final estimate = AiService.parseNutritionLabel(
        '{"calories":420,"serving_grams":999,"units":[{"label":"个","grams":25}]}',
      );

      expect(estimate.grams, 25);
      expect(estimate.portionLabel, '1个');
      expect(estimate.calories, closeTo(105, 0.001));
      expect(estimate.caloriesPer100g, closeTo(420, 0.001));
    });

    test('rejects malformed content and missing calories', () {
      expect(
        () => AiService.parseNutritionLabel('不是 JSON'),
        throwsA(isA<AiException>()),
      );
      expect(
        () => AiService.parseNutritionLabel(
          '{"calories":0,"assumptions":["未识别到营养成分表"]}',
        ),
        throwsA(isA<AiException>()),
      );
      expect(
        () => AiService.parseNutritionLabel('{"protein_g":5}'),
        throwsA(isA<AiException>()),
      );
    });
  });

  group('local model recognition', () {
    const noKey = AiConfig(
      baseUrl: 'https://example.com/v1',
      model: 'test-model',
      apiKey: '',
      enabled: true,
    );
    const cloud = AiConfig(
      baseUrl: 'https://example.com/v1',
      model: 'test-model',
      apiKey: 'sk-test',
      enabled: true,
    );

    late AppDatabase db;
    late Directory tempDir;
    late String imagePath;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      tempDir = Directory.systemTemp.createTempSync('qingka_local_ai_');
      imagePath = '${tempDir.path}${Platform.pathSeparator}food.jpg';
      File(imagePath).writeAsBytesSync(const [1, 2, 3]);
    });

    tearDown(() async {
      await db.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Future<({AiService ai, LocalModelService local, FakeLocalRuntime runtime})>
    setup({
      LocalModelTier tier = LocalModelTier.standard,
      String? Function(LocalModelTier, List<LocalPromptMessage>)? response,
      Dio? dio,
    }) async {
      final runtime = FakeLocalRuntime();
      if (response != null) {
        runtime.onComplete = (t, messages) async =>
            response(t, messages) ?? '{}';
      }
      final store = FakeLocalStore(installed: {tier});
      final local = makeLocalModelService(db, runtime: runtime, store: store);
      await db.setSetting(SettingsKeys.localModelTier, tier.name);
      await local.initialize();
      // Selecting a tier is persisted above; initialize already read it.
      return (
        ai: AiService(localModel: local, dio: dio),
        local: local,
        runtime: runtime,
      );
    }

    test(
      'canRecognize prefers cloud, then local, and respects flags',
      () async {
        final noLocal = AiService();
        expect(await noLocal.canRecognize(noKey), isFalse);

        final built = await setup();
        expect(await built.ai.canRecognize(noKey), isTrue);
        expect(
          await built.ai.canRecognize(noKey.copyWith(enabled: false)),
          isFalse,
        );
        // A misconfigured cloud config still counts when local fallback is
        // ready, because cloud failures fall back to the local model.
        expect(
          await built.ai.canRecognize(
            noKey.copyWith(apiKey: 'sk-test', baseUrl: ''),
          ),
          isTrue,
        );
        expect(
          await noLocal.canRecognize(noKey.copyWith(engine: AiEngine.local)),
          isFalse,
        );
        expect(
          await built.ai.canRecognize(noKey.copyWith(engine: AiEngine.local)),
          isTrue,
        );
        expect(built.runtime.prompts, isEmpty);
        built.local.dispose();
      },
    );

    test('describeMeal uses the standard local model with draft context', () async {
      final built = await setup(
        response: (tier, messages) {
          expect(messages.first.text, contains('当前待记录清单'));
          expect(messages.first.text, contains('只输出一个 JSON 对象'));
          expect(messages.last.text, contains('米饭和番茄炒蛋'));
          return '{"items":[{"name":"米饭","quantity":1,"unit":"碗","grams":150,"calories":174,"protein_g":3.9,"fat_g":0.45,"carbs_g":38.85,"sodium_mg":3,"category":"主食"}],"reply":"已记下 1 碗米饭。"}';
        },
      );

      final result = await built.ai.describeMeal(
        message: '米饭和番茄炒蛋',
        draft: const [],
        config: noKey,
      );

      expect(result.local, isTrue);
      expect(result.fallbackFromCloud, isTrue);
      expect(result.mock, isFalse);
      expect(result.items, hasLength(1));
      expect(result.items.single.name, '米饭');
      expect(result.reply, '已记下 1 碗米饭。');
      expect(built.runtime.maxTokensUsed, [900]);
      expect(built.runtime.jsonModes, [true]);
      built.local.dispose();
    });

    test('lite describeMeal accepts one short item and rejects scope', () async {
      var response =
          '{"items":[{"name":"苹果","quantity":1,"unit":"个","grams":200,"calories":104,"protein_g":0.5,"fat_g":0.3,"carbs_g":27,"sodium_mg":2,"category":"水果","confidence":0.8}],"meal_type":null,"reply":"已记下 1 个苹果。"}';
      final built = await setup(
        tier: LocalModelTier.lite,
        response: (tier, messages) => response,
      );
      expect(built.runtime.loadedTier, isNull);

      final ok = await built.ai.describeMeal(
        message: '一个苹果',
        draft: const [],
        config: noKey,
      );
      expect(ok.local, isTrue);
      expect(ok.mock, isFalse);
      expect(ok.items.single.name, '苹果');
      expect(built.runtime.prompts.single.first.text, contains('只识别这一项食物'));
      expect(built.runtime.maxTokensUsed, [260]);
      expect(built.runtime.loadedTier, LocalModelTier.lite);

      await expectLater(
        built.ai.describeMeal(
          message: '一碗米饭两个鸡蛋',
          draft: const [],
          config: noKey,
        ),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            liteMultiItemMessage,
          ),
        ),
      );
      await expectLater(
        built.ai.describeMeal(
          message: '米饭',
          draft: const [
            AiFoodItem(
              name: '米饭',
              grams: 150,
              calories: 174,
              proteinG: 0,
              fatG: 0,
              carbsG: 0,
              sodiumMg: 0,
            ),
          ],
          config: noKey,
        ),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            contains('多轮修改'),
          ),
        ),
      );
      expect(built.runtime.prompts, hasLength(1));

      response = '{"items":[{"name":"米饭","grams":150,"calories":174},{"name":"鸡蛋","grams":50,"calories":72}],"reply":"两项"}';
      final single = await built.ai.describeMeal(
        message: '米饭',
        draft: const [],
        config: noKey,
      );
      expect(single.local, isTrue);
      expect(single.items.single.name, '米饭');

      await expectLater(
        built.ai.describeMeal(message: '米饭鸡蛋', draft: const [], config: noKey),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            liteMultiItemMessage,
          ),
        ),
      );
      built.local.dispose();
    });

    test('lite describeMeal drops example items and duplicates', () async {
      var response =
          '{"items":[{"name":"苹果","grams":200,"calories":104},{"name":"米饭","quantity":1,"unit":"碗","grams":150,"calories":174},{"name":"米饭","grams":150,"calories":174}],"reply":"已记下 1 碗米饭"}';
      final built = await setup(
        tier: LocalModelTier.lite,
        response: (tier, messages) => response,
      );

      final result = await built.ai.describeMeal(
        message: '一碗米饭',
        draft: const [],
        config: noKey,
      );

      expect(result.local, isTrue);
      expect(result.items.single.name, '米饭');
      expect(result.items.single.quantity, 1);
      expect(result.items.single.unit, '碗');

      response = '{"items":[{"name":"米饭","grams":150,"calories":174},{"name":"一碗米饭","grams":150,"calories":174}],"reply":"已记下"}';
      final nested = await built.ai.describeMeal(
        message: '一碗米饭',
        draft: const [],
        config: noKey,
      );
      expect(nested.items.single.name, '一碗米饭');
      built.local.dispose();
    });

    test('analyzeImage uses the local vision model and marks result', () async {
      final built = await setup(
        response: (tier, messages) {
          expect(messages.first.text, AiPrompts.localPhotoSystem);
          expect(messages.first.text, isNot(contains('营养估算助手')));
          expect(messages.last.text, contains('备选名'));
          expect(messages.last.imagePath, imagePath);
          return '{"dishes":[{"name":"宫保鸡丁","category":"菜品","grams":220,"calories":440,"protein_g":33,"fat_g":26.4,"carbs_g":17.6,"sodium_mg":1540,"confidence":0.72}],"note":"ok","image_quality":"good"}';
        },
      );

      final result = await built.ai.analyzeImage(
        path: imagePath,
        config: noKey,
      );

      expect(result.local, isTrue);
      expect(result.mock, isFalse);
      expect(result.items.single.name, '宫保鸡丁');
      expect(result.note, 'ok');
      expect(built.runtime.maxTokensUsed, [700]);
      expect(built.runtime.loadedPaths, ['/models/Qwen3.5-2B-UD-Q4_K_XL.gguf']);
      built.local.dispose();
    });

    test('lite rejects photo recognition before inference', () async {
      final built = await setup(tier: LocalModelTier.lite);

      await expectLater(
        built.ai.analyzeImage(path: imagePath, config: noKey),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            liteVisionUnsupportedMessage,
          ),
        ),
      );
      await expectLater(
        built.ai.analyzeNutritionLabel(path: imagePath, config: noKey),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            liteVisionUnsupportedMessage,
          ),
        ),
      );
      expect(built.runtime.prompts, isEmpty);
      built.local.dispose();
    });

    test('custom tier handles multi-turn describe and rejects photo', () async {
      var response =
          '{"items":[{"name":"红烧肉","quantity":1,"unit":"份","grams":150,"calories":480,"protein_g":15,"fat_g":42,"carbs_g":6,"sodium_mg":600,"category":"肉蛋","confidence":0.85},{"name":"米饭","quantity":1,"unit":"碗","grams":150,"calories":174,"protein_g":3.9,"fat_g":0.5,"carbs_g":38.9,"sodium_mg":3,"category":"主食","confidence":0.85}],"meal_type":"lunch","reply":"已记下红烧肉和米饭。"}';
      final built = await setup(
        tier: LocalModelTier.custom,
        response: (tier, messages) => response,
      );

      final first = await built.ai.describeMeal(
        message: '中午吃了红烧肉',
        draft: const [],
        config: noKey,
      );
      expect(first.local, isTrue);
      expect(first.mealType, 'lunch');

      response = '{"items":[{"name":"红烧肉","quantity":2,"unit":"份","grams":300,"calories":960,"protein_g":30,"fat_g":84,"carbs_g":12,"sodium_mg":1200,"category":"肉蛋","confidence":0.85}],"meal_type":"lunch","reply":"已改成 2 份红烧肉并去掉米饭。"}';
      final edited = await built.ai.describeMeal(
        message: '红烧肉改成两份，米饭不要了',
        draft: first.items,
        config: noKey,
      );
      expect(edited.items, hasLength(1));
      expect(edited.items.single.grams, 300);
      expect(built.runtime.prompts.last[1].text, contains('当前待记录清单'));

      await expectLater(
        built.ai.analyzeImage(path: imagePath, config: noKey),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            textOnlyVisionUnsupportedMessage,
          ),
        ),
      );
      built.local.dispose();
    });

    test('analyzeImage keeps the demo result without cloud or local', () async {
      final result = await AiService().analyzeImage(
        path: imagePath,
        config: noKey,
      );
      expect(result.mock, isTrue);
      expect(result.local, isFalse);
    });

    test('analyzeNutritionLabel reads labels with the local model', () async {
      final built = await setup(
        response: (tier, messages) {
          expect(messages.first.text, contains('营养成分表'));
          expect(messages.last.imagePath, imagePath);
          return '{"name":"苏打饼干","category":"零食","serving_grams":30,"serving_label":"1小包","units":[{"label":"包","grams":30}],"energy_kj":2000,"protein_g":8,"fat_g":20,"carbs_g":60,"sodium_mg":400,"confidence":0.8}';
        },
      );

      final estimate = await built.ai.analyzeNutritionLabel(
        path: imagePath,
        config: noKey,
      );

      expect(estimate.local, isTrue);
      expect(estimate.name, '苏打饼干');
      expect(estimate.grams, 30);
      expect(estimate.caloriesPer100g, closeTo(2000 / 4.184, 0.001));
      expect(estimate.proteinPer100g, closeTo(8, 0.001));
      expect(built.runtime.maxTokensUsed, [420]);
      built.local.dispose();
    });

    test('analyzeNutritionLabel explains when no model is available', () async {
      await expectLater(
        AiService().analyzeNutritionLabel(path: imagePath, config: noKey),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            contains('拍营养表需要配置 API Key'),
          ),
        ),
      );
    });

    test('estimateDish and estimateDishProfile run locally', () async {
      var profile = false;
      final built = await setup(
        response: (tier, messages) {
          if (messages.first.text.contains('份量估算助手')) {
            profile = true;
            return '{"name":"小笼汤包","category":"主食","grams":25,"portion_label":"1个","units":[{"label":"个","grams":25}],"calories":55,"protein_g":3,"fat_g":2.5,"carbs_g":5,"sodium_mg":120,"confidence":0.7}';
          }
          return '{"name":"番茄炒蛋","category":"菜品","grams":200,"calories":270,"protein_g":12.4,"fat_g":19.6,"carbs_g":11.2,"sodium_mg":680,"confidence":0.7}';
        },
      );

      final dish = await built.ai.estimateDish(
        name: '番茄炒蛋',
        grams: 200,
        config: noKey,
      );
      expect(dish.assumptions, contains('本地模型估算'));
      expect(dish.calories, 270);

      final estimate = await built.ai.estimateDishProfile(
        name: '小笼汤包',
        config: noKey,
      );
      expect(profile, isTrue);
      expect(estimate.local, isTrue);
      expect(estimate.assumptions, contains('本地模型估算'));
      expect(estimate.grams, 25);
      expect(estimate.caloriesPer100g, closeTo(220, 0.001));
      expect(built.runtime.maxTokensUsed, [400, 500]);
      built.local.dispose();
    });

    test('estimateDish reports a clear error with no cloud or local', () async {
      await expectLater(
        AiService().estimateDish(name: '番茄炒蛋', grams: 200, config: noKey),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            '请先配置 API Key 或下载本地模型',
          ),
        ),
      );
    });

    test('cloud failure automatically falls back to the local model', () async {
      final adapter = _FakeHttpAdapter(
        (_) async => _errorBody(500, 'server exploded'),
      );
      final built = await setup(
        dio: _fakeDio(adapter),
        response: (tier, messages) => '{"items":[{"name":"米饭","quantity":1,"unit":"碗","grams":150,"calories":174,"protein_g":3.9,"fat_g":0.45,"carbs_g":38.85,"sodium_mg":3,"category":"主食"}],"reply":"已记下 1 碗米饭。"}',
      );

      final result = await built.ai.describeMeal(
        message: '一碗米饭',
        draft: const [],
        config: cloud,
      );

      expect(result.local, isTrue);
      expect(result.fallbackFromCloud, isTrue);
      expect(result.mock, isFalse);
      expect(result.items.single.name, '米饭');
      expect(adapter.requests, hasLength(1));
      expect(
        adapter.requests.single.path,
        'https://example.com/v1/chat/completions',
      );
      expect(built.runtime.loadedTier, LocalModelTier.standard);
      built.local.dispose();
    });

    test(
      'cloud success keeps the cloud result without running local',
      () async {
        final adapter = _FakeHttpAdapter(
          (_) async => _chatBody(
            '{"items":[{"name":"燕麦粥","quantity":1,"unit":"碗","grams":250,"calories":160,"protein_g":6,"fat_g":3,"carbs_g":28,"sodium_mg":40,"category":"主食"}],"reply":"已记下 1 碗燕麦粥。"}',
          ),
        );
        final built = await setup(
          dio: _fakeDio(adapter),
          response: (tier, messages) =>
              throw StateError('local should not run'),
        );

        final result = await built.ai.describeMeal(
          message: '一碗燕麦粥',
          draft: const [],
          config: cloud,
        );

        expect(result.local, isFalse);
        expect(result.fallbackFromCloud, isFalse);
        expect(result.items.single.name, '燕麦粥');
        expect(adapter.requests, hasLength(1));
        expect(built.runtime.prompts, isEmpty);
        built.local.dispose();
      },
    );

    test('malformed cloud response falls back to local parsing', () async {
      final adapter = _FakeHttpAdapter((_) async => _chatBody('这不是 JSON'));
      final built = await setup(
        dio: _fakeDio(adapter),
        response: (tier, messages) => '{"items":[{"name":"苹果","quantity":1,"unit":"个","grams":200,"calories":104,"protein_g":0.5,"fat_g":0.3,"carbs_g":27,"sodium_mg":2,"category":"水果"}],"reply":"已记下 1 个苹果。"}',
      );

      final result = await built.ai.describeMeal(
        message: '一个苹果',
        draft: const [],
        config: cloud,
      );

      expect(result.local, isTrue);
      expect(result.fallbackFromCloud, isTrue);
      expect(result.items.single.name, '苹果');
      expect(adapter.requests, hasLength(1));
      expect(built.runtime.prompts, hasLength(1));
      built.local.dispose();
    });

    test('malformed cloud envelope also falls back to local parsing', () async {
      final adapter = _FakeHttpAdapter(
        (_) async => _jsonBody({
          'choices': [null],
        }, 200),
      );
      final built = await setup(
        dio: _fakeDio(adapter),
        response: (tier, messages) => '{"items":[{"name":"苹果","quantity":1,"unit":"个","grams":200,"calories":104,"protein_g":0.5,"fat_g":0.3,"carbs_g":27,"sodium_mg":2,"category":"水果"}],"reply":"已记下 1 个苹果。"}',
      );

      final result = await built.ai.describeMeal(
        message: '一个苹果',
        draft: const [],
        config: cloud,
      );

      expect(result.local, isTrue);
      expect(result.fallbackFromCloud, isTrue);
      expect(result.items.single.name, '苹果');
      expect(adapter.requests, hasLength(1));
      expect(built.runtime.prompts, hasLength(1));
      built.local.dispose();
    });

    test('cloud fallback applies to photo, label and dish estimates', () async {
      final adapter = _FakeHttpAdapter(
        (_) async => _errorBody(503, 'upstream unavailable'),
      );
      final built = await setup(
        dio: _fakeDio(adapter),
        response: (tier, messages) {
          final system = messages.first.text;
          if (system.contains('营养成分表')) {
            return '{"name":"苏打饼干","category":"零食","serving_grams":30,"serving_label":"1小包","units":[{"label":"包","grams":30}],"energy_kj":2000,"protein_g":8,"fat_g":20,"carbs_g":60,"sodium_mg":400,"confidence":0.8}';
          }
          if (system.contains('份量估算助手')) {
            return '{"name":"小笼汤包","category":"主食","grams":25,"portion_label":"1个","units":[{"label":"个","grams":25}],"calories":55,"protein_g":3,"fat_g":2.5,"carbs_g":5,"sodium_mg":120,"confidence":0.7}';
          }
          if (messages.last.imagePath != null) {
            return '{"dishes":[{"name":"宫保鸡丁","category":"菜品","grams":220,"calories":440,"protein_g":33,"fat_g":26.4,"carbs_g":17.6,"sodium_mg":1540,"confidence":0.72}],"note":"ok","image_quality":"good"}';
          }
          return '{"name":"番茄炒蛋","category":"菜品","grams":200,"calories":270,"protein_g":12.4,"fat_g":19.6,"carbs_g":11.2,"sodium_mg":680,"confidence":0.7}';
        },
      );

      final image = await built.ai.analyzeImage(path: imagePath, config: cloud);
      expect(image.local, isTrue);
      expect(image.fallbackFromCloud, isTrue);
      expect(image.items.single.name, '宫保鸡丁');

      final label = await built.ai.analyzeNutritionLabel(
        path: imagePath,
        config: cloud,
      );
      expect(label.local, isTrue);
      expect(label.fallbackFromCloud, isTrue);
      expect(label.name, '苏打饼干');

      final dish = await built.ai.estimateDish(
        name: '番茄炒蛋',
        grams: 200,
        config: cloud,
      );
      expect(dish.local, isTrue);
      expect(dish.fallbackFromCloud, isTrue);
      expect(dish.assumptions, contains('本地模型估算'));

      final profile = await built.ai.estimateDishProfile(
        name: '小笼汤包',
        config: cloud,
      );
      expect(profile.local, isTrue);
      expect(profile.fallbackFromCloud, isTrue);
      expect(profile.assumptions, contains('本地模型估算'));
      expect(profile.grams, 25);

      expect(adapter.requests, hasLength(4));
      expect(built.runtime.prompts, hasLength(4));
      built.local.dispose();
    });

    test('local engine skips cloud even with a valid API key', () async {
      final adapter = _FakeHttpAdapter(
        (_) async => throw StateError('cloud must not be called'),
      );
      final built = await setup(
        dio: _fakeDio(adapter),
        response: (tier, messages) => '{"items":[{"name":"米饭","quantity":1,"unit":"碗","grams":150,"calories":174,"protein_g":3.9,"fat_g":0.45,"carbs_g":38.85,"sodium_mg":3,"category":"主食"}],"reply":"已记下 1 碗米饭。"}',
      );
      final config = cloud.copyWith(engine: AiEngine.local);

      expect(config.isChatReady, isFalse);
      final result = await built.ai.describeMeal(
        message: '一碗米饭',
        draft: const [],
        config: config,
      );

      expect(result.local, isTrue);
      expect(result.fallbackFromCloud, isFalse);
      expect(result.items.single.name, '米饭');
      expect(adapter.requests, isEmpty);
      expect(built.runtime.prompts, hasLength(1));
      built.local.dispose();
    });

    test('local engine without a model reports not ready', () async {
      final adapter = _FakeHttpAdapter(
        (_) async => _chatBody('{"items":[],"reply":"不应调用"}'),
      );
      final local = makeLocalModelService(db);
      final ai = AiService(localModel: local, dio: _fakeDio(adapter));
      final config = cloud.copyWith(engine: AiEngine.local);

      expect(await ai.canRecognize(config), isFalse);
      await expectLater(
        ai.describeMeal(message: '一碗米饭', draft: const [], config: config),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            contains('本地模型尚未就绪'),
          ),
        ),
      );
      expect(adapter.requests, isEmpty);
      local.dispose();
    });

    test('cloud failure with lite vision explains tier limitation', () async {
      final adapter = _FakeHttpAdapter(
        (_) async => _errorBody(500, 'server exploded'),
      );
      final built = await setup(
        tier: LocalModelTier.lite,
        dio: _fakeDio(adapter),
      );

      await expectLater(
        built.ai.analyzeImage(path: imagePath, config: cloud),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            allOf(contains('云端请求失败'), contains('0.8B 极速档'), contains('2B 主力档')),
          ),
        ),
      );
      expect(adapter.requests, hasLength(1));
      expect(built.runtime.prompts, isEmpty);
      built.local.dispose();
    });

    test('cloud and local failures combine both error messages', () async {
      final adapter = _FakeHttpAdapter(
        (_) async => _errorBody(500, 'server exploded'),
      );
      final built = await setup(
        dio: _fakeDio(adapter),
        response: (tier, messages) => throw FakeRuntimeFailure('local blew up'),
      );

      await expectLater(
        built.ai.describeMeal(message: '一碗米饭', draft: const [], config: cloud),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('云端请求失败'),
              contains('本地模型回退也失败'),
              contains('local blew up'),
            ),
          ),
        ),
      );
      expect(adapter.requests, hasLength(1));
      expect(built.runtime.prompts, hasLength(1));
      built.local.dispose();
    });
  });

  group('cloud request robustness', () {
    const cloud = AiConfig(
      baseUrl: 'https://example.com/v1',
      model: 'test-vision-model',
      apiKey: 'sk-test',
      enabled: true,
    );

    late Directory tempDir;
    late String imagePath;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('qingka_cloud_ai_');
      imagePath = '${tempDir.path}${Platform.pathSeparator}food.jpg';
      File(imagePath).writeAsBytesSync(const [1, 2, 3]);
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test(
      'decodeJsonObject tolerates thinking tags, trailing prose and commas',
      () {
        expect(
          AiService.decodeJsonObject(
            '<think>先看图片 {盘子里有菜}</think>\n```json\n'
            '{"dishes":[{"name":"米饭",}],}\n```\n备注：{以上}',
          ),
          isNotNull,
        );
        expect(
          AiService.decodeJsonObject('{"dishes":[{"name":"米饭"}')?['dishes'],
          isA<List>(),
        );
        expect(AiService.decodeJsonObject('<think>还没想完</think>'), isNull);
        expect(AiService.decodeJsonObject('没有 JSON'), isNull);
      },
    );

    test('analyzeImage retries independently when json_mode, temperature and max_tokens are rejected', () async {
      final bodies = <Map<String, dynamic>>[];
      final adapter = _FakeHttpAdapter((options) async {
        final body = Map<String, dynamic>.from(options.data as Map);
        bodies.add(body);
        if (body['response_format'] != null) {
          return _errorBody(400, 'response_format json_object is unsupported');
        }
        if (body.containsKey('temperature')) {
          return _errorBody(
            400,
            'Unsupported value: temperature does not support 0.2 with this model',
          );
        }
        if (body.containsKey('max_tokens')) {
          return _errorBody(
            400,
            'Use max_completion_tokens instead of max_tokens',
          );
        }
        return _chatBody(
          '{"dishes":[{"name":"牛肉面","grams":450,"calories":560}]}',
        );
      });
      final ai = AiService(dio: _fakeDio(adapter));

      final result = await ai.analyzeImage(path: imagePath, config: cloud);

      expect(result.items.single.name, '牛肉面');
      expect(bodies, hasLength(4));
      expect(bodies.last.containsKey('temperature'), isFalse);
      expect(bodies.last.containsKey('response_format'), isFalse);
      expect(bodies.last.containsKey('max_tokens'), isFalse);
      expect(bodies.last['max_completion_tokens'], 4096);
    });

    test('analyzeImage retries with a larger budget when reasoning consumes tokens', () async {
      final budgets = <int>[];
      final adapter = _FakeHttpAdapter((options) async {
        final body = Map<String, dynamic>.from(options.data as Map);
        budgets.add(body['max_tokens'] as int);
        if (budgets.length < 3) {
          return _jsonBody({
            'choices': [
              {
                'finish_reason': 'length',
                'message': {'content': '', 'reasoning_content': '我在看…'},
              },
            ],
          }, 200);
        }
        return _chatBody(
          '{"dishes":[{"name":"煎饺","grams":180,"calories":390}]}',
        );
      });
      final ai = AiService(dio: _fakeDio(adapter));

      final result = await ai.analyzeImage(path: imagePath, config: cloud);

      expect(result.items.single.name, '煎饺');
      expect(budgets, [4096, 8192, 16384]);
    });

    test('analyzeImage retries on gateway 502 caused by reasoning budget exhaustion', () async {
      final budgets = <int>[];
      final adapter = _FakeHttpAdapter((options) async {
        final body = Map<String, dynamic>.from(options.data as Map);
        budgets.add(body['max_tokens'] as int);
        if (budgets.length == 1) {
          return _errorBody(
            502,
            'OpenCode Go: an empty reply (the model answered nothing; try again) '
            '— cut at its length, the whole output spent on reasoning '
            "(the request's limit was 4096 tokens: raise max_tokens in the agent, or ask for less reasoning)",
          );
        }
        return _chatBody(
          '{"dishes":[{"name":"牛肉面","grams":400,"calories":520}]}',
        );
      });
      final ai = AiService(dio: _fakeDio(adapter));

      final result = await ai.analyzeImage(path: imagePath, config: cloud);

      expect(result.items.single.name, '牛肉面');
      expect(budgets, [4096, 8192]);
    });

    test(
      'analyzeImage gives up after max budget on repeated reasoning 502',
      () async {
        final adapter = _FakeHttpAdapter(
          (_) async => _errorBody(
            502,
            'OpenCode Go: an empty reply — the whole output spent on reasoning',
          ),
        );
        final ai = AiService(dio: _fakeDio(adapter));

        await expectLater(
          ai.analyzeImage(path: imagePath, config: cloud),
          throwsA(
            isA<AiException>().having(
              (e) => e.message,
              'message',
              contains('请求失败（502）'),
            ),
          ),
        );
        expect(adapter.requests, hasLength(3));
      },
    );

    test(
      'testConnection leaves enough token budget for reasoning models',
      () async {
        final bodies = <Map<String, dynamic>>[];
        final adapter = _FakeHttpAdapter((options) async {
          if (options.path.endsWith('/models')) {
            return _jsonBody({
              'data': [
                {'id': 'qwen4-35b-a3b'},
              ],
            }, 200);
          }
          bodies.add(Map<String, dynamic>.from(options.data as Map));
          return _chatBody('OK');
        });
        final ai = AiService(dio: _fakeDio(adapter));

        await ai.testConnection(cloud);

        expect(bodies, hasLength(1));
        expect(bodies.single['max_tokens'], 4096);
      },
    );

    test(
      'adds OpenCode Go session headers only for opencode.ai hosts',
      () async {
        Future<List<RequestOptions>> run(String baseUrl) async {
          final adapter = _FakeHttpAdapter((options) async {
            if (options.path.endsWith('/models')) {
              return _jsonBody({
                'data': [
                  {'id': 'deepseek-v4.1-flash'},
                ],
              }, 200);
            }
            return _chatBody('OK');
          });
          final ai = AiService(dio: _fakeDio(adapter));
          await ai.testConnection(
            AiConfig(
              baseUrl: baseUrl,
              model: 'deepseek-v4.1-flash',
              apiKey: 'sk-test',
              enabled: true,
            ),
          );
          return adapter.requests;
        }

        final opencode = await run('https://opencode.ai/zen/go/v1');
        expect(opencode, hasLength(2));
        final session = opencode.first.headers['x-opencode-session'];
        expect(session, isA<String>());
        expect(session as String, startsWith('qingka-'));
        expect(opencode.last.headers['x-opencode-session'], session);
        for (final request in opencode) {
          expect(request.headers['User-Agent'], 'qingka/1.0.0');
        }

        final other = await run('https://api.example.com/v1');
        expect(other, hasLength(2));
        for (final request in other) {
          expect(request.headers.containsKey('x-opencode-session'), isFalse);
          expect(request.headers.containsKey('User-Agent'), isFalse);
        }
      },
    );

    test(
      'salvages a JSON object from reasoning_content when content is empty',
      () async {
        final adapter = _FakeHttpAdapter(
          (_) async => _jsonBody({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {
                  'content': '',
                  'reasoning_content':
                      '结论是 {"dishes":[{"name":"鸡蛋","grams":50,"calories":72}]}',
                },
              },
            ],
          }, 200),
        );
        final ai = AiService(dio: _fakeDio(adapter));

        final result = await ai.analyzeImage(path: imagePath, config: cloud);
        expect(result.items.single.name, '鸡蛋');
        expect(adapter.requests, hasLength(1));
      },
    );

    test(
      'non-vision local fallback explains the tier limitation once',
      () async {
        final adapter = _FakeHttpAdapter(
          (_) async => _chatBody('抱歉，我无法识别这张图片'),
        );
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final runtime = FakeLocalRuntime();
        final store = FakeLocalStore(installed: {LocalModelTier.lite});
        final local = makeLocalModelService(db, runtime: runtime, store: store);
        await db.setSetting(SettingsKeys.localModelTier, 'lite');
        await local.initialize();
        addTearDown(local.dispose);

        final ai = AiService(localModel: local, dio: _fakeDio(adapter));
        await expectLater(
          ai.analyzeImage(path: imagePath, config: cloud),
          throwsA(
            isA<AiException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('云端请求失败（模型没有返回可解析的 JSON）'),
                contains('0.8B 极速档'),
                contains('2B 主力档'),
                isNot(contains('本地模型回退也失败：极速档')),
              ),
            ),
          ),
        );
      },
    );
  });

  group('parseBbox', () {
    test('keeps a valid normalized box', () {
      expect(AiService.parseBbox([0.1, 0.2, 0.3, 0.4]), [0.1, 0.2, 0.3, 0.4]);
    });

    test('accepts short map keys and clamps to the image', () {
      expect(AiService.parseBbox({'x': '0.8', 'y': 0.9, 'w': 0.5, 'h': 0.5}), [
        0.8,
        0.9,
        closeTo(0.2, 0.0001),
        closeTo(0.1, 0.0001),
      ]);
    });

    test('rejects missing or degenerate boxes', () {
      expect(AiService.parseBbox(null), isNull);
      expect(AiService.parseBbox([0.1, 0.2]), isNull);
      expect(AiService.parseBbox([0, 0, 0, 0]), isNull);
      expect(
        AiService.parseBbox({'x': 'nope', 'y': 0, 'w': 0.2, 'h': 0.2}),
        isNull,
      );
    });
  });
}
