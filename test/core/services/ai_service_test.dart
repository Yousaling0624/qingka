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
}
