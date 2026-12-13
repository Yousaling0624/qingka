import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/trend_advice.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/trend_advice_service.dart';

TrendSummary makeSummary({
  int rangeDays = 7,
  int loggedDays = 7,
  double avgIntake = 1700,
  double avgBurn = 2400,
  double avgDeficit = 700,
  double plannedDeficit = 500,
  double proteinPct = 22,
  double fatPct = 30,
  double carbsPct = 48,
  double? weightChangeKg,
  double? weightChangePerWeekKg,
  double? weightChangePctPerWeek,
  double bmr = 1600,
  double safeMinCalories = 1500,
}) {
  return TrendSummary(
    rangeDays: rangeDays,
    loggedDays: loggedDays,
    avgIntake: avgIntake,
    avgBurn: avgBurn,
    avgDeficit: avgDeficit,
    plannedDeficit: plannedDeficit,
    proteinPct: proteinPct,
    fatPct: fatPct,
    carbsPct: carbsPct,
    weightChangeKg: weightChangeKg,
    weightChangePerWeekKg: weightChangePerWeekKg,
    weightChangePctPerWeek: weightChangePctPerWeek,
    bmr: bmr,
    safeMinCalories: safeMinCalories,
    dayKey: '2026-12-13',
  );
}

String adviceJson({
  String encouragement = '这周记录了 7 天，节奏很稳。',
  String observation = '平均摄入 1700 kcal，实际缺口 700 kcal/天；体重下降 0.5 kg。',
  List<String> suggestions = const ['晚餐加一份鸡胸或豆腐。', '每天多走 10 分钟。'],
}) {
  return jsonEncode({
    'encouragement': encouragement,
    'observation': observation,
    'suggestions': suggestions,
  });
}

void main() {
  final service = TrendAdviceService(AiService());

  group('fallback', () {
    test('asks for more days without conclusions below 3 logged days', () {
      for (final days in [0, 1, 2]) {
        final advice = service.fallback(makeSummary(loggedDays: days));

        expect(advice.insufficientData, isTrue);
        expect(advice.observation, '再记录几天，就能给你更准的建议。');
        expect(advice.suggestions, hasLength(1));
        expect(advice.suggestions.single, contains('连续 3 天'));
        expect(advice.fromAi, isFalse);
      }
      expect(
        service.fallback(makeSummary(loggedDays: 0)).encouragement,
        '愿意打开趋势页看看，已经是很好的开始。',
      );
      expect(
        service.fallback(makeSummary(loggedDays: 1)).encouragement,
        '已经留下 1 天记录，先把这份关注保持住。',
      );
      expect(
        service.fallback(makeSummary(loggedDays: 2)).encouragement,
        '已经记录了 2 天，节奏正在慢慢建立。',
      );
    });

    test('summarizes intake, deficit, weight and macros with enough data', () {
      final advice = service.fallback(
        makeSummary(
          weightChangeKg: -0.5,
          weightChangePerWeekKg: -0.58,
          weightChangePctPerWeek: -0.77,
        ),
      );

      expect(advice.insufficientData, isFalse);
      expect(advice.observation, contains('平均摄入 1700 kcal'));
      expect(advice.observation, contains('实际缺口 700 kcal/天'));
      expect(advice.observation, contains('记录了 7/7 天'));
      expect(advice.observation, contains('体重下降 0.5 kg'));
      expect(advice.observation, contains('蛋白质 22%'));
      expect(advice.suggestions.length, inInclusiveRange(1, 3));
    });

    test('omits a weekly rate that would round to zero', () {
      final advice = service.fallback(
        makeSummary(
          weightChangeKg: -0.1,
          weightChangePerWeekKg: -0.02,
          weightChangePctPerWeek: -0.03,
        ),
      );

      expect(advice.observation, contains('体重下降 0.1 kg'));
      expect(advice.observation, isNot(contains('kg/周')));
    });

    test('handles a surplus and missing weight data without blame', () {
      final advice = service.fallback(
        makeSummary(avgIntake: 2400, avgBurn: 2200, avgDeficit: -200),
      );

      expect(advice.observation, contains('摄入比消耗高 200 kcal/天'));
      expect(advice.observation, contains('体重记录还少'));
      expect(advice.suggestions.first, contains('摄入比消耗高 200 kcal'));
      expect(advice.suggestions.first, contains('不用大幅节食'));
    });

    test('never recommends eating below the safe floor', () {
      final advice = service.fallback(
        makeSummary(avgIntake: 1100, safeMinCalories: 1500),
      );

      expect(advice.suggestions.first, contains('低于安全下限'));
      expect(advice.suggestions.first, contains('1500 kcal 以上'));
      expect(advice.suggestions.length, lessThanOrEqualTo(3));
    });

    test('suggests slowing down when weight loss is too fast', () {
      final advice = service.fallback(
        makeSummary(
          weightChangeKg: -1.2,
          weightChangePerWeekKg: -1.2,
          weightChangePctPerWeek: -1.6,
        ),
      );

      expect(advice.suggestions.first, contains('偏快'));
      expect(advice.suggestions.first, contains('把计划缺口调小一些'));
      expect(advice.suggestions.first, contains('蛋白质和睡眠'));
    });

    test('compares actual deficit with the plan in both directions', () {
      final under = service.fallback(
        makeSummary(avgDeficit: 200, plannedDeficit: 500),
      );
      expect(under.suggestions.first, contains('实际缺口比计划少约 300 kcal'));
      expect(under.suggestions.first, contains('多走 10–15 分钟'));

      final over = service.fallback(
        makeSummary(avgDeficit: 900, plannedDeficit: 500),
      );
      expect(over.suggestions.first, contains('实际缺口比计划大 400 kcal'));
      expect(over.suggestions.first, contains('适当加一点主食或蛋白质'));
    });

    test('adds macro suggestions and caps the list at three', () {
      final advice = service.fallback(
        makeSummary(
          proteinPct: 10,
          fatPct: 40,
          carbsPct: 60,
          avgIntake: 1000,
          safeMinCalories: 1500,
          weightChangeKg: -1.2,
          weightChangePerWeekKg: -1.2,
          weightChangePctPerWeek: -1.6,
          loggedDays: 3,
        ),
      );

      expect(advice.suggestions, hasLength(3));
      expect(advice.suggestions[0], contains('低于安全下限'));
      expect(advice.suggestions[1], contains('偏快'));
      expect(advice.suggestions[2], contains('蛋白质占比约 10%'));
    });
  });

  group('parse', () {
    test('accepts valid JSON, including a fenced block', () {
      final advice = service.parse(
        '```json\n${adviceJson()}\n```',
        makeSummary(),
      );

      expect(advice, isNotNull);
      expect(advice!.fromAi, isTrue);
      expect(advice.insufficientData, isFalse);
      expect(advice.encouragement, '这周记录了 7 天，节奏很稳。');
      expect(advice.suggestions, hasLength(2));
    });

    test('marks advice as insufficient when the data is thin', () {
      final advice = service.parse(adviceJson(), makeSummary(loggedDays: 1));

      expect(advice, isNotNull);
      expect(advice!.insufficientData, isTrue);
    });

    test('rejects malformed, incomplete and overlong payloads', () {
      final longText = List.filled(81, '好').join();
      final cases = <String, String>{
        'not json': '这不是 JSON',
        'missing suggestions': jsonEncode({
          'encouragement': '这周记录了 7 天，节奏很稳。',
          'observation': '平均摄入 1700 kcal，实际缺口 700 kcal/天。',
        }),
        'four suggestions': adviceJson(
          suggestions: ['第一条建议。', '第二条建议。', '第三条建议。', '第四条建议。'],
        ),
        'newline': adviceJson(encouragement: '第一行\n第二行'),
        'overlong encouragement': adviceJson(encouragement: longText),
        'empty suggestion': adviceJson(suggestions: ['   ']),
      };

      for (final entry in cases.entries) {
        expect(
          service.parse(entry.value, makeSummary()),
          isNull,
          reason: entry.key,
        );
      }
    });

    test('rejects medical, shaming and extreme diet language', () {
      final cases = <String, String>{
        'medical': adviceJson(encouragement: '建议就医诊断。'),
        'shaming': adviceJson(encouragement: '太胖了要少吃。'),
        'below bmr': adviceJson(suggestions: ['每天摄入低于基础代谢也能瘦。']),
        'skip dinner': adviceJson(suggestions: ['不吃晚饭，第二天会轻一点。']),
        'purge': adviceJson(suggestions: ['吃完可以催吐，避免吸收。']),
        'low calories': adviceJson(suggestions: ['每天只吃 1000 kcal 就够了。']),
        'low intake verb': adviceJson(suggestions: ['把每天摄入控制在 1200 kcal。']),
      };

      for (final entry in cases.entries) {
        expect(
          service.parse(entry.value, makeSummary()),
          isNull,
          reason: entry.key,
        );
      }
    });

    test('requires a slow-down suggestion when weight loss is too fast', () {
      final summary = makeSummary(
        weightChangeKg: -1.2,
        weightChangePerWeekKg: -1.2,
        weightChangePctPerWeek: -1.6,
      );

      expect(service.parse(adviceJson(), summary), isNull);
      expect(
        service.parse(adviceJson(suggestions: ['把计划缺口调小一些，先放慢速度。']), summary),
        isNotNull,
      );
    });

    test('requires eating-enough guidance when intake is below the floor', () {
      final summary = makeSummary(avgIntake: 1100, safeMinCalories: 1500);

      expect(service.parse(adviceJson(), summary), isNull);
      expect(
        service.parse(
          adviceJson(suggestions: ['先把每天吃到 1500 kcal 以上，再谈缺口。']),
          summary,
        ),
        isNotNull,
      );
    });

    test('allows calorie numbers that describe a deficit', () {
      final advice = service.parse(
        adviceJson(
          suggestions: ['每天减少 500 kcal，把缺口控制在 300–500 kcal。', '每天多走 10 分钟。'],
        ),
        makeSummary(),
      );

      expect(advice, isNotNull);
      expect(advice!.suggestions.first, contains('每天减少 500 kcal'));
    });
  });

  group('cache', () {
    const advice = TrendAdvice(
      encouragement: '这周记录了 7 天，节奏很稳。',
      observation: '平均摄入 1700 kcal，实际缺口 700 kcal/天。',
      suggestions: ['晚餐加一份鸡胸或豆腐。'],
      insufficientData: false,
      fromAi: true,
    );

    test('round-trips today and the same data key', () {
      final raw = TrendAdviceService.encodeCache(
        advice: advice,
        dateKey: '2026-12-13',
        dataKey: 'key',
      );
      final decoded = TrendAdviceService.decodeCache(
        raw: raw,
        dateKey: '2026-12-13',
        dataKey: 'key',
        summary: makeSummary(),
      );

      expect(decoded, isNotNull);
      expect(decoded!.fromAi, isTrue);
      expect(decoded.encouragement, advice.encouragement);
      expect(decoded.observation, advice.observation);
      expect(decoded.suggestions, advice.suggestions);
    });

    test('ignores another day, another data key and corrupt entries', () {
      final raw = TrendAdviceService.encodeCache(
        advice: advice,
        dateKey: '2026-12-13',
        dataKey: 'key',
      );

      expect(
        TrendAdviceService.decodeCache(
          raw: raw,
          dateKey: '2026-12-14',
          dataKey: 'key',
          summary: makeSummary(),
        ),
        isNull,
      );
      expect(
        TrendAdviceService.decodeCache(
          raw: raw,
          dateKey: '2026-12-13',
          dataKey: 'other',
          summary: makeSummary(),
        ),
        isNull,
      );
      expect(
        TrendAdviceService.decodeCache(
          raw: '{bad',
          dateKey: '2026-12-13',
          dataKey: 'key',
          summary: makeSummary(),
        ),
        isNull,
      );
      expect(
        TrendAdviceService.decodeCache(
          raw: null,
          dateKey: '2026-12-13',
          dataKey: 'key',
          summary: makeSummary(),
        ),
        isNull,
      );
    });

    test('does not reuse unsafe cached copy', () {
      const unsafe = TrendAdvice(
        encouragement: '这周记录了 7 天，节奏很稳。',
        observation: '平均摄入 1700 kcal，实际缺口 700 kcal/天。',
        suggestions: ['每天只吃 1000 kcal 就够了。'],
        insufficientData: false,
        fromAi: true,
      );
      final raw = TrendAdviceService.encodeCache(
        advice: unsafe,
        dateKey: '2026-12-13',
        dataKey: 'key',
      );

      expect(
        TrendAdviceService.decodeCache(
          raw: raw,
          dateKey: '2026-12-13',
          dataKey: 'key',
          summary: makeSummary(),
        ),
        isNull,
      );
    });

    test('cache and attempt keys are scoped by range', () {
      expect(
        TrendAdviceService.cacheKey(7),
        '${SettingsKeys.trendAdviceCachePrefix}7',
      );
      expect(
        TrendAdviceService.attemptKey(30),
        '${SettingsKeys.trendAdviceAttemptPrefix}30',
      );
    });
  });
}
