import 'dates.dart';

class LogStreak {
  const LogStreak({
    required this.current,
    required this.longest,
    required this.todayLogged,
    this.activeDays = const <DateTime>{},
  });

  /// Consecutive recorded days ending today (or yesterday when today is not
  /// recorded yet, so the streak survives until the day is over).
  final int current;

  /// Longest consecutive run anywhere in history.
  final int longest;

  final bool todayLogged;

  /// Normalized start-of-day timestamps that contain at least one record.
  final Set<DateTime> activeDays;

  bool isActive(DateTime day) => activeDays.contains(startOfDay(day));
}

int _dayNumber(DateTime day) =>
    DateTime.utc(day.year, day.month, day.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

/// Counts consecutive days with at least one record (meal entry or weight log).
///
/// Only calendar days up to [now] count; duplicate records on the same day
/// count once and future timestamps are ignored.
LogStreak computeLogStreak({required Iterable<DateTime> times, DateTime? now}) {
  final reference = now ?? DateTime.now();
  final today = startOfDay(reference);
  final todayNumber = _dayNumber(today);

  final numbers = <int>{};
  final activeDays = <DateTime>{};
  for (final time in times) {
    final day = startOfDay(time);
    final number = _dayNumber(day);
    if (number > todayNumber) continue;
    if (numbers.add(number)) activeDays.add(day);
  }

  final sorted = numbers.toList()..sort();
  var longest = 0;
  var run = 0;
  int? previous;
  for (final number in sorted) {
    run = previous != null && number == previous + 1 ? run + 1 : 1;
    if (run > longest) longest = run;
    previous = number;
  }

  final todayLogged = numbers.contains(todayNumber);
  var cursor = todayLogged ? todayNumber : todayNumber - 1;
  var current = 0;
  while (numbers.contains(cursor)) {
    current++;
    cursor--;
  }

  return LogStreak(
    current: current,
    longest: longest,
    todayLogged: todayLogged,
    activeDays: Set.unmodifiable(activeDays),
  );
}
