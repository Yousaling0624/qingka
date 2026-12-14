import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../utils/dates.dart';
import '../utils/nutrition.dart';

/// Snapshot rendered by the Android home-screen widget. Kept as plain strings
/// so Kotlin can display it without re-implementing any nutrition math.
@immutable
class HomeWidgetPayload {
  const HomeWidgetPayload({
    required this.caption,
    required this.remaining,
    required this.over,
    required this.intake,
    required this.budget,
    required this.macros,
    required this.day,
    required this.updatedLabel,
  });

  /// 还可吃 / 已超出
  final String caption;

  /// Absolute remaining (or over) calories, rounded.
  final String remaining;
  final bool over;
  final String intake;
  final String budget;
  final String macros;

  /// Calendar day key (`yyyy-MM-dd`) the snapshot was built for.
  final String day;
  final String updatedLabel;

  Map<String, Object> toMap() => {
    'caption': caption,
    'remaining': remaining,
    'over': over,
    'intake': intake,
    'budget': budget,
    'macros': macros,
    'day': day,
    'updatedLabel': updatedLabel,
  };

  @override
  bool operator ==(Object other) =>
      other is HomeWidgetPayload &&
      other.caption == caption &&
      other.remaining == remaining &&
      other.over == over &&
      other.intake == intake &&
      other.budget == budget &&
      other.macros == macros &&
      other.day == day &&
      other.updatedLabel == updatedLabel;

  @override
  int get hashCode => Object.hash(
    caption,
    remaining,
    over,
    intake,
    budget,
    macros,
    day,
    updatedLabel,
  );
}

/// Builds the widget snapshot from today's budget, totals and clock.
HomeWidgetPayload buildHomeWidgetPayload({
  required DailyEnergyBudget budget,
  required DayTotals totals,
  required DateTime now,
}) {
  final over = budget.isOver;
  final remaining = over ? budget.overCalories : budget.remainingCalories;
  String grams(double value) => formatNutrient(value, maxDecimals: 0);
  return HomeWidgetPayload(
    caption: over ? '已超出' : '还可吃',
    remaining: remaining.abs().round().toString(),
    over: over,
    intake: totals.calories.round().toString(),
    budget: budget.calorieBudget.round().toString(),
    macros:
        '蛋白 ${grams(totals.proteinG)}g · 脂肪 ${grams(totals.fatG)}g · '
        '碳水 ${grams(totals.carbsG)}g',
    day: dateKey(now),
    updatedLabel: formatTime(now),
  );
}

class HomeWidgetService {
  const HomeWidgetService();

  static const _channel = MethodChannel('qingka/home_widget');

  Future<void> update(HomeWidgetPayload payload) async {
    try {
      await _channel.invokeMethod<void>('update', payload.toMap());
    } on MissingPluginException {
      // Widgets are Android-only; tests and other platforms are no-ops.
    } catch (e) {
      debugPrint('Home widget update failed: $e');
    }
  }
}
