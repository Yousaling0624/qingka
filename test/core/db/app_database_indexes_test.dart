import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'creates lookup indexes for foods, meal entries and weight logs',
    () async {
      final rows = await db
          .customSelect("SELECT name FROM sqlite_master WHERE type = 'index'")
          .get();
      final names = rows.map((row) => row.read<String>('name')).toSet();
      expect(
        names,
        containsAll(<String>[
          'idx_foods_name',
          'idx_foods_category',
          'idx_meal_entries_eaten_at',
          'idx_meal_entries_food_id',
          'idx_weight_logs_logged_at',
        ]),
      );
    },
  );

  test('getFoodsByIds returns only requested rows', () async {
    await db.batch((batch) {
      batch.insertAll(db.foods, [
        FoodsCompanion.insert(
          id: 'a',
          name: '米饭',
          category: '主食',
          caloriesPer100g: 116,
          proteinPer100g: 2.6,
          fatPer100g: 0.3,
          carbsPer100g: 25.9,
          sodiumPer100g: 2,
        ),
        FoodsCompanion.insert(
          id: 'b',
          name: '鸡蛋',
          category: '肉蛋',
          caloriesPer100g: 144,
          proteinPer100g: 13.3,
          fatPer100g: 8.8,
          carbsPer100g: 2.8,
          sodiumPer100g: 131,
        ),
      ]);
    });

    final foods = await db.getFoodsByIds(['a', 'a', 'missing']);
    expect(foods.map((food) => food.id), ['a']);
    expect(await db.getFoodsByIds(const []), isEmpty);
  });
}
