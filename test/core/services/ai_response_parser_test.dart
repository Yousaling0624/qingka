import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/services/ai_response_parser.dart';

void main() {
  group('AiResponseParser.extractJsonObject', () {
    test('extracts fenced JSON with trailing prose and commas', () {
      final decoded = AiResponseParser.extractJsonObject(
        '```json\n'
        '{"dishes":[{"name":"米饭",},],}\n'
        '```\n'
        '备注：以上',
      );

      expect(decoded, isNotNull);
      expect((decoded!['dishes'] as List).single, {'name': '米饭'});
    });

    test('recovers a truncated object', () {
      final decoded = AiResponseParser.extractJsonObject(
        '{"dishes":[{"name":"牛肉面"',
      );

      expect(decoded?['dishes'], isA<List>());
      expect(((decoded!['dishes'] as List).single as Map)['name'], '牛肉面');
    });

    test('ignores comments in otherwise valid JSON', () {
      final decoded = AiResponseParser.extractJsonObject(
        '{"name":"牛肉面", // 主要菜品\n"grams":450}',
      );

      expect(decoded, {'name': '牛肉面', 'grams': 450});
    });

    test('prefers an outer object over nested object fragments', () {
      final decoded = AiResponseParser.extractJsonObject(
        '结果如下 {"dishes":[{"name":"米饭"}],"note":"ok"}',
      );

      expect(decoded?['note'], 'ok');
      expect(decoded?['dishes'], isA<List>());
    });

    test('returns null when there is no usable object', () {
      expect(AiResponseParser.extractJsonObject('没有 JSON'), isNull);
      expect(AiResponseParser.extractJsonObject('   '), isNull);
    });
  });
}
