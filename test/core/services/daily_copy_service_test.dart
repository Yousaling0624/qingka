import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/services/daily_copy_service.dart';

void main() {
  DailyCopyContext context({
    DateTime? now,
    double remainingCalories = 400,
    double remainingProteinG = 20,
    int entryCount = 4,
  }) => DailyCopyContext(
    now: now ?? DateTime(2026, 1, 15, 12),
    usageDays: 10,
    remainingCalories: remainingCalories,
    remainingProteinG: remainingProteinG,
    fastingLabel: '进食窗口',
    weightChange7d: -0.5,
    entryCount: entryCount,
  );

  String payload(String greeting, String tip) =>
      jsonEncode({'greeting': greeting, 'tip': tip});

  test('fallback greets by time of day', () {
    final cases = <DateTime, String>{
      DateTime(2026, 1, 15, 5): '早上好',
      DateTime(2026, 1, 15, 10, 59): '早上好',
      DateTime(2026, 1, 15, 11): '中午好',
      DateTime(2026, 1, 15, 13, 59): '中午好',
      DateTime(2026, 1, 15, 14): '下午好',
      DateTime(2026, 1, 15, 17, 59): '下午好',
      DateTime(2026, 1, 15, 18): '晚上好',
      DateTime(2026, 1, 15, 23): '晚上好',
    };

    for (final entry in cases.entries) {
      final copy = DailyCopyService.fallback(context(now: entry.key));
      expect(copy.greeting, entry.value);
      expect(copy.fromAi, isFalse);
      expect(copy.tip.runes.length, lessThanOrEqualTo(36));
    }
  });

  test('fallback prioritizes the remaining protein branch', () {
    final copy = DailyCopyService.fallback(
      context(remainingProteinG: 38.4, remainingCalories: -100),
    );

    expect(copy.tip, '蛋白质还差 38g，午餐加一份鸡胸或豆腐。');
    expect(copy.tip.runes.length, lessThanOrEqualTo(36));
    expect(copy.fromAi, isFalse);
  });

  test('fallback uses the next meal label from the time of day', () {
    final morning = DailyCopyService.fallback(
      context(now: DateTime(2026, 1, 15, 8), remainingProteinG: 30),
    );
    final evening = DailyCopyService.fallback(
      context(now: DateTime(2026, 1, 15, 19), remainingProteinG: 30),
    );
    final largeDeficit = DailyCopyService.fallback(
      context(now: DateTime(2026, 1, 15, 8), remainingProteinG: 80),
    );

    expect(morning.tip, contains('早餐加一份鸡胸或豆腐'));
    expect(evening.tip, contains('晚餐加一份鸡胸或豆腐'));
    expect(largeDeficit.tip, contains('接下来每餐都补一份肉蛋豆奶'));
    expect(largeDeficit.tip.runes.length, lessThanOrEqualTo(36));
  });

  test('fallback reports an exceeded calorie target', () {
    final copy = DailyCopyService.fallback(
      context(remainingProteinG: 5, remainingCalories: -120),
    );

    expect(copy.tip, '今天已超过目标，晚些散步一会儿就好。');
    expect(copy.fromAi, isFalse);
  });

  test('fallback uses the neutral tip otherwise', () {
    final copy = DailyCopyService.fallback(
      context(remainingProteinG: 5, remainingCalories: 400),
    );

    expect(copy.tip, '按自己的节奏记录，今天也在稳步前进。');
    expect(copy.fromAi, isFalse);
  });

  test('cache signature is stable for identical data', () {
    expect(
      DailyCopyService.signature(context()),
      DailyCopyService.signature(context()),
    );
  });

  test('cache signature changes when the day, period or intake changes', () {
    final base = DailyCopyService.signature(context());

    expect(
      DailyCopyService.signature(context(now: DateTime(2026, 1, 16, 12))),
      isNot(base),
    );
    expect(
      DailyCopyService.signature(context(now: DateTime(2026, 1, 15, 15))),
      isNot(base),
    );
    expect(DailyCopyService.signature(context(entryCount: 0)), isNot(base));
    expect(
      DailyCopyService.signature(context(remainingCalories: 250)),
      isNot(base),
    );
    expect(
      DailyCopyService.signature(context(remainingProteinG: 12)),
      isNot(base),
    );
  });

  test('parses valid daily copy, including fenced JSON', () {
    final plain = DailyCopyService.parse(payload('下午好', '蛋白质还差一点，晚餐加点豆腐。'));
    final fenced = DailyCopyService.parse(
      '```json\n${payload('下午好', '蛋白质还差一点，晚餐加点豆腐。')}\n```',
    );

    expect(plain, isNotNull);
    expect(plain!.greeting, '下午好');
    expect(plain.tip, '蛋白质还差一点，晚餐加点豆腐。');
    expect(plain.fromAi, isTrue);
    expect(fenced, isNotNull);
    expect(fenced!.fromAi, isTrue);
  });

  test('accepts exactly 14 greeting runes and 36 tip runes', () {
    final copy = DailyCopyService.parse(
      payload(List.filled(14, '早').join(), List.filled(36, '好').join()),
    );

    expect(copy, isNotNull);
  });

  test('rejects a 15-rune greeting and a 37-rune tip', () {
    expect(
      DailyCopyService.parse(payload(List.filled(15, '早').join(), '正常提示')),
      isNull,
    );
    expect(
      DailyCopyService.parse(payload('下午好', List.filled(37, '好').join())),
      isNull,
    );
  });

  test('rejects unsafe medical claims, promises and body shaming', () {
    for (final word in ['诊断', '保证', '太胖']) {
      expect(
        DailyCopyService.parse(payload('下午好', '今天也要$word地记录')),
        isNull,
        reason: word,
      );
    }

    expect(DailyCopyService.isSafe('今天也要好好吃饭'), isTrue);
    for (final word in [
      '诊断',
      '治疗',
      '药物',
      '疾病',
      '病情',
      '医嘱',
      '保证',
      '包瘦',
      '一定瘦',
      '暴瘦',
      '羞耻',
      '太胖',
      '肥胖',
      '焦虑',
      '不吃早餐',
      '不吃晚餐',
      '只吃一顿',
      '代餐',
      '催吐',
    ]) {
      expect(DailyCopyService.isSafe('不要$word'), isFalse, reason: word);
    }
  });

  test('rejects empty, newline and malformed content', () {
    expect(DailyCopyService.parse(payload('', '正常提示')), isNull);
    expect(DailyCopyService.parse(payload('下午好', '')), isNull);
    expect(DailyCopyService.parse(payload('下午\n好', '正常提示')), isNull);
    expect(DailyCopyService.parse(payload('下午好', '正常\n提示')), isNull);
    expect(DailyCopyService.parse('{"greeting":"下午好"}'), isNull);
    expect(DailyCopyService.parse('不是 JSON'), isNull);
  });
}
