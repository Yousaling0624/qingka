import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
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
