import '../db/app_database.dart';

/// One food the user has logged recently, together with its last entry so the
/// add-food screen can repeat the exact portion with one tap.
class FoodHistoryItem {
  const FoodHistoryItem({
    required this.food,
    required this.count,
    required this.lastEatenAt,
    required this.lastEntry,
  });

  final Food food;

  /// Number of log entries for this food in the history window.
  final int count;
  final DateTime lastEatenAt;
  final MealEntry lastEntry;
}

class FoodHistory {
  const FoodHistory({this.recent = const [], this.frequent = const []});

  static const empty = FoodHistory();

  /// Most recently eaten foods first.
  final List<FoodHistoryItem> recent;

  /// Most frequently eaten foods first (ties broken by recency).
  final List<FoodHistoryItem> frequent;

  bool get isEmpty => recent.isEmpty && frequent.isEmpty;
}

/// Aggregates log entries into "最近" and "常吃" lists. Entries whose food was
/// deleted or whose `foodId` is missing are skipped because there is nothing
/// to quick-add against.
FoodHistory buildFoodHistory({
  required List<MealEntry> entries,
  required List<Food> foods,
  int limit = 8,
}) {
  if (entries.isEmpty || foods.isEmpty || limit <= 0) {
    return FoodHistory.empty;
  }
  final foodsById = {for (final food in foods) food.id: food};
  final counts = <String, int>{};
  final latest = <String, MealEntry>{};
  for (final entry in entries) {
    final foodId = entry.foodId;
    if (foodId == null || foodId.isEmpty) continue;
    if (!foodsById.containsKey(foodId)) continue;
    counts[foodId] = (counts[foodId] ?? 0) + 1;
    final current = latest[foodId];
    if (current == null || entry.eatenAt.isAfter(current.eatenAt)) {
      latest[foodId] = entry;
    }
  }
  if (latest.isEmpty) return FoodHistory.empty;

  final items = [
    for (final entry in latest.entries)
      FoodHistoryItem(
        food: foodsById[entry.key]!,
        count: counts[entry.key]!,
        lastEatenAt: entry.value.eatenAt,
        lastEntry: entry.value,
      ),
  ];

  final recent = [...items]
    ..sort((a, b) {
      final byTime = b.lastEatenAt.compareTo(a.lastEatenAt);
      if (byTime != 0) return byTime;
      return a.food.id.compareTo(b.food.id);
    });
  final frequent = [...items]
    ..sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      if (byCount != 0) return byCount;
      final byTime = b.lastEatenAt.compareTo(a.lastEatenAt);
      if (byTime != 0) return byTime;
      return a.food.id.compareTo(b.food.id);
    });

  return FoodHistory(
    recent: recent.take(limit).toList(growable: false),
    frequent: frequent.take(limit).toList(growable: false),
  );
}
