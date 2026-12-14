import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/utils/meal_copy.dart';

import '../../support/fixtures.dart';

void main() {
  final entry = makeMealEntry(
    id: 'old',
    foodId: 'food-9',
    name: '鸡胸肉',
    grams: 120,
    unitLabel: '块',
    unitGrams: 60,
    unitAmount: 2,
    calories: 198,
    proteinG: 37.2,
    fatG: 4.3,
    carbsG: 0,
    sodiumMg: 88,
    photoPath: '/tmp/photo.jpg',
    aiConfidence: 0.82,
    mealType: 'dinner',
    eatenAt: DateTime(2026, 1, 10, 19, 30, 15),
  );

  test('copyEntryAs preserves the whole portion and nutrition snapshot', () {
    final copy = copyEntryAs(
      entry: entry,
      id: 'new',
      eatenAt: DateTime(2026, 1, 15, 12),
      mealType: 'lunch',
    );

    expect(copy.id.value, 'new');
    expect(copy.eatenAt.value, DateTime(2026, 1, 15, 12));
    expect(copy.mealType.value, 'lunch');
    expect(copy.foodId.value, 'food-9');
    expect(copy.name.value, '鸡胸肉');
    expect(copy.grams.value, 120);
    expect(copy.unitLabel.value, '块');
    expect(copy.unitGrams.value, 60);
    expect(copy.unitAmount.value, 2);
    expect(copy.calories.value, 198);
    expect(copy.proteinG.value, 37.2);
    expect(copy.fatG.value, 4.3);
    expect(copy.carbsG.value, 0);
    expect(copy.sodiumMg.value, 88);
    expect(copy.photoPath.value, '/tmp/photo.jpg');
    expect(copy.aiConfidence.value, 0.82);
  });

  test('copyEntryToDay keeps time of day and meal slot on target day', () {
    final copy = copyEntryToDay(
      entry,
      DateTime(2026, 2, 3, 23, 59),
      newId: 'copy',
    );
    expect(copy.id.value, 'copy');
    expect(copy.eatenAt.value, DateTime(2026, 2, 3, 19, 30, 15));
    expect(copy.mealType.value, 'dinner');
    expect(copy.name.value, '鸡胸肉');
  });

  test('repeatEntryToday stamps today at now and keeps meal', () {
    final copy = repeatEntryToday(
      entry,
      DateTime(2026, 3, 1, 8, 15),
      newId: 'repeat',
    );
    expect(copy.id.value, 'repeat');
    expect(copy.eatenAt.value, DateTime(2026, 3, 1, 8, 15));
    expect(copy.mealType.value, 'dinner');
    expect(copy.grams.value, 120);
  });
}
