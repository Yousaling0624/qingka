import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/food_units.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/ai_service.dart';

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
