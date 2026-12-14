import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/utils/streak.dart';

void main() {
  final now = DateTime(2026, 3, 15, 12);
  DateTime day(int offset, {int hour = 9}) =>
      DateTime(2026, 3, 15 + offset, hour);

  test('counts consecutive days ending today', () {
    final streak = computeLogStreak(
      times: [day(-2), day(-1), day(0)],
      now: now,
    );

    expect(streak.current, 3);
    expect(streak.longest, 3);
    expect(streak.todayLogged, isTrue);
    expect(streak.isActive(day(0)), isTrue);
    expect(streak.isActive(day(-3)), isFalse);
  });

  test('keeps the streak alive when today is not recorded yet', () {
    final streak = computeLogStreak(times: [day(-2), day(-1)], now: now);

    expect(streak.current, 2);
    expect(streak.todayLogged, isFalse);
  });

  test('a missed day breaks the current streak but not the longest', () {
    final streak = computeLogStreak(
      times: [day(-5), day(-4), day(-3), day(-1)],
      now: now,
    );

    expect(streak.current, 1);
    expect(streak.longest, 3);
    expect(streak.todayLogged, isFalse);
  });

  test('duplicate records on one day count once', () {
    final streak = computeLogStreak(
      times: [day(0, hour: 8), day(0, hour: 12), day(0, hour: 20)],
      now: now,
    );

    expect(streak.current, 1);
    expect(streak.longest, 1);
  });

  test('ignores future timestamps', () {
    final streak = computeLogStreak(times: [day(0), day(1), day(2)], now: now);

    expect(streak.current, 1);
    expect(streak.longest, 1);
  });

  test('empty history has zero streak', () {
    final streak = computeLogStreak(times: const [], now: now);

    expect(streak.current, 0);
    expect(streak.longest, 0);
    expect(streak.todayLogged, isFalse);
  });
}
