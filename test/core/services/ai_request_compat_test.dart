import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/services/ai_request_compat.dart';

void main() {
  group('AiRequestCompatibility', () {
    test('classifies unsupported request parameters', () {
      expect(
        AiRequestCompatibility.rejectsJsonMode(
          'response_format json_object is unsupported',
        ),
        isTrue,
      );
      expect(
        AiRequestCompatibility.rejectsTemperature(
          'Unsupported value: temperature does not support 0.2',
        ),
        isTrue,
      );
      expect(
        AiRequestCompatibility.rejectsMaxTokens(
          'Use max_completion_tokens instead of max_tokens',
        ),
        isTrue,
      );
      expect(
        AiRequestCompatibility.rejectsJsonMode('network timeout'),
        isFalse,
      );
    });

    test('classifies vision and reasoning-budget errors', () {
      expect(
        AiRequestCompatibility.rejectsImages('model does not support vision'),
        isTrue,
      );
      expect(
        AiRequestCompatibility.isReasoningBudgetError(
          'empty reply because tokens were spent on reasoning',
        ),
        isTrue,
      );
      expect(
        AiRequestCompatibility.isReasoningBudgetError('empty reply'),
        isFalse,
      );
    });

    test('detects OpenCode Go gateway hosts', () {
      expect(
        AiRequestCompatibility.isOpenCodeHost('https://opencode.ai/zen/go/v1'),
        isTrue,
      );
      expect(
        AiRequestCompatibility.isOpenCodeHost(
          'https://opencode.ai/inference/go/openai/v1',
        ),
        isTrue,
      );
      expect(
        AiRequestCompatibility.isOpenCodeHost('https://api.opencode.ai/v1'),
        isTrue,
      );
      expect(
        AiRequestCompatibility.isOpenCodeHost('https://notopencode.ai/v1'),
        isFalse,
      );
      expect(
        AiRequestCompatibility.isOpenCodeHost('https://example.com/v1'),
        isFalse,
      );
      expect(AiRequestCompatibility.isOpenCodeHost(''), isFalse);
    });
  });
}
