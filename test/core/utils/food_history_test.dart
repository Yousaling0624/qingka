import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/utils/food_history.dart';

import '../../support/fixtures.dart';

void main() {
  test('empty or foodless entries produce an empty history', () {
    expect(buildFoodHistory(entries: [], foods: []).isEmpty, isTrue);
    final entry = makeMealEntry(foodId: null);
    expect(
      buildFoodHistory(entries: [entry], foods: [makeFood()]).isEmpty,
      isTrue,
    );
  });

  test('skips entries whose food was deleted', () {
    final food = makeFood(id: 'a');
    final history = buildFoodHistory(
      entries: [
        makeMealEntry(id: 'e1', foodId: 'a'),
        makeMealEntry(id: 'e2', foodId: 'gone'),
      ],
      foods: [food],
    );
    expect(history.recent.single.food.id, 'a');
  });

  test('orders recent by recency and frequent by count then recency', () {
    final rice = makeFood(id: 'rice', name: '米饭');
    final egg = makeFood(id: 'egg', name: '鸡蛋');
    final apple = makeFood(id: 'apple', name: '苹果');
    final entries = [
      makeMealEntry(
        id: '1',
        foodId: 'rice',
        eatenAt: DateTime(2026, 1, 10, 12),
      ),
      makeMealEntry(
        id: '2',
        foodId: 'rice',
        eatenAt: DateTime(2026, 1, 12, 12),
      ),
      makeMealEntry(id: '3', foodId: 'egg', eatenAt: DateTime(2026, 1, 13, 8)),
      makeMealEntry(
        id: '4',
        foodId: 'apple',
        eatenAt: DateTime(2026, 1, 13, 15),
      ),
    ];

    final history = buildFoodHistory(
      entries: entries,
      foods: [rice, egg, apple],
    );

    expect(history.recent.map((i) => i.food.id), ['apple', 'egg', 'rice']);
    expect(history.frequent.map((i) => i.food.id), ['rice', 'apple', 'egg']);
    final riceItem = history.frequent.first;
    expect(riceItem.count, 2);
    expect(riceItem.lastEntry.id, '2');
    expect(riceItem.lastEatenAt, DateTime(2026, 1, 12, 12));
  });

  test('respects the limit', () {
    final foods = [
      for (var i = 0; i < 5; i++) makeFood(id: 'f$i', name: 'F$i'),
    ];
    final entries = [
      for (var i = 0; i < 5; i++)
        makeMealEntry(
          id: 'e$i',
          foodId: 'f$i',
          eatenAt: DateTime(2026, 1, 10 + i),
        ),
    ];
    final history = buildFoodHistory(entries: entries, foods: foods, limit: 3);
    expect(history.recent, hasLength(3));
    expect(history.frequent, hasLength(3));
  });
}
