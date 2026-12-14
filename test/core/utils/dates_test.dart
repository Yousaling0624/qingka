import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/utils/dates.dart';

void main() {
  group('day boundaries', () {
    test('startOfDay removes time', () {
      expect(
        startOfDay(DateTime(2026, 1, 31, 23, 59, 59)),
        DateTime(2026, 1, 31),
      );
    });

    test('endOfDay crosses month and year boundaries', () {
      expect(endOfDay(DateTime(2026, 1, 31)), DateTime(2026, 2, 1));
      expect(endOfDay(DateTime(2026, 12, 31)), DateTime(2027, 1, 1));
    });

    test('isSameDay ignores time and distinguishes adjacent days', () {
      expect(
        isSameDay(DateTime(2026, 1, 15, 0, 1), DateTime(2026, 1, 15, 23, 59)),
        isTrue,
      );
      expect(
        isSameDay(DateTime(2026, 1, 15, 23, 59), DateTime(2026, 1, 16)),
        isFalse,
      );
      expect(isSameDay(DateTime(2026, 1, 31), DateTime(2026, 2, 1)), isFalse);
    });
  });

  group('formatting', () {
    test('formats Chinese dates and weekday', () {
      expect(formatDateCn(DateTime(2026, 1, 1)), '1月1日 周四');
      expect(formatShortDate(DateTime(2026, 1, 1)), '1/1');
    });

    test('formats times and combined date time', () {
      final time = DateTime(2026, 1, 1, 9, 5);
      expect(formatTime(time), '09:05');
      expect(formatDateTime(time), '1月1日 09:05');
    });

    test('maps meal labels', () {
      expect(mealTypeLabel('breakfast'), '早餐');
      expect(mealTypeLabel('lunch'), '午餐');
      expect(mealTypeLabel('dinner'), '晚餐');
      expect(mealTypeLabel('snack'), '加餐');
      expect(mealTypeLabel('other'), '记录');
    });

    test('detects meal type around boundaries', () {
      expect(mealTypeForTime(DateTime(2026, 1, 1, 4, 59)), 'snack');
      expect(mealTypeForTime(DateTime(2026, 1, 1, 5)), 'breakfast');
      expect(mealTypeForTime(DateTime(2026, 1, 1, 9, 59)), 'breakfast');
      expect(mealTypeForTime(DateTime(2026, 1, 1, 10)), 'lunch');
      expect(mealTypeForTime(DateTime(2026, 1, 1, 14, 59)), 'lunch');
      expect(mealTypeForTime(DateTime(2026, 1, 1, 15)), 'dinner');
      expect(mealTypeForTime(DateTime(2026, 1, 1, 20, 59)), 'dinner');
      expect(mealTypeForTime(DateTime(2026, 1, 1, 21)), 'snack');
      expect(mealTypeForTime(DateTime(2026, 1, 1)), 'snack');
    });

    test('formats calories, grams and signed values', () {
      expect(formatKcal(123.6), '124 kcal');
      expect(formatGrams(100), '100 g');
      expect(formatGrams(100.04), '100 g');
      expect(formatGrams(100.4), '100.4 g');
      expect(formatSigned(5), '+5');
      expect(formatSigned(-5), '-5');
      expect(formatSigned(0), '0');
    });
  });

  test('formatRelativeDay names nearby calendar days and falls back', () {
    final now = DateTime(2026, 12, 14, 9);
    expect(formatRelativeDay(DateTime(2026, 12, 14), now: now), '今天');
    expect(formatRelativeDay(DateTime(2026, 12, 13), now: now), '昨天');
    expect(formatRelativeDay(DateTime(2026, 12, 12), now: now), '前天');
    expect(formatRelativeDay(DateTime(2026, 12, 10), now: now), '4天前');
    expect(formatRelativeDay(DateTime(2026, 12, 15), now: now), '明天');
    expect(formatRelativeDay(DateTime(2026, 12, 16), now: now), '后天');
    expect(formatRelativeDay(DateTime(2026, 12, 17), now: now), '3天后');
    // Cross-month / cross-year calendar arithmetic still works.
    expect(
      formatRelativeDay(DateTime(2026, 12, 31), now: DateTime(2027, 1, 1, 1)),
      '昨天',
    );
  });
}
