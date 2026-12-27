import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/repositories/food_repository.dart';
import 'package:qingka/core/services/barcode_food_service.dart';

import '../../support/fixtures.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late FoodRepository repository;

  setUp(() {
    now = DateTime(2026, 1, 15, 12, 30);
    db = AppDatabase.forTesting(NativeDatabase.memory(), clock: () => now);
    repository = FoodRepository(db, () => now);
  });

  tearDown(() => db.close());

  Future<Food> createFood({
    String? name,
    String? barcode,
    Food? existing,
  }) async {
    final result = await repository.saveCustomFood(
      existing: existing,
      barcode: barcode ?? '',
      name: name ?? '番茄炒蛋',
      category: '菜品',
      caloriesPer100g: 180,
      proteinPer100g: 9.5,
      fatPer100g: 11.2,
      carbsPer100g: 7.8,
      sodiumPer100g: 410,
      defaultPortionGrams: 220,
      portionLabel: '1 盘',
      unitsJson: '[{"label":"盘","grams":220}]',
    );
    return result.food!;
  }

  test('creating custom food stamps ownership and injected time', () async {
    final result = await repository.saveCustomFood(
      name: '番茄炒蛋',
      category: '菜品',
      caloriesPer100g: 180,
      proteinPer100g: 9.5,
      fatPer100g: 11.2,
      carbsPer100g: 7.8,
      sodiumPer100g: 410,
      defaultPortionGrams: 220,
      portionLabel: '1 盘',
      unitsJson: '[{"label":"盘","grams":220}]',
    );

    expect(result.created, isTrue);
    expect(result.duplicate, isNull);
    final food = result.food!;
    expect(food.source, 'custom');
    expect(food.isCustom, isTrue);
    expect(food.pinyin, '');
    expect(food.createdAt, now);
    expect(food.updatedAt, now);
  });

  test('duplicate manual name is rejected without writing', () async {
    await createFood();
    final result = await repository.saveCustomFood(
      name: '番茄炒蛋',
      category: '菜品',
      caloriesPer100g: 150,
      proteinPer100g: 8,
      fatPer100g: 9,
      carbsPer100g: 6,
      sodiumPer100g: 300,
      defaultPortionGrams: 200,
      portionLabel: '1 盘',
      unitsJson: '[]',
    );

    expect(result.food, isNull);
    expect(result.duplicate?.name, '番茄炒蛋');
    expect(await db.getAllFoods(), hasLength(1));
  });

  test(
    'barcode binding allows duplicate names and uses deterministic id',
    () async {
      await createFood(name: '冰红茶');
      final result = await repository.saveCustomFood(
        barcode: '6921168593910',
        name: '冰红茶',
        category: '饮品',
        caloriesPer100g: 40,
        proteinPer100g: 0,
        fatPer100g: 0,
        carbsPer100g: 10,
        sodiumPer100g: 1,
        defaultPortionGrams: 250,
        portionLabel: '1 瓶',
        unitsJson: '[]',
      );

      expect(result.created, isTrue);
      expect(result.duplicate, isNull);
      expect(result.food!.id, BarcodeFoodService.foodIdFor('6921168593910'));
      expect(await db.getAllFoods(), hasLength(2));
    },
  );

  test('editing preserves identity and creation metadata', () async {
    final original = makeFood(
      id: 'custom-1',
      name: '番茄炒蛋',
      source: 'custom',
      isCustom: true,
      portionLabel: '1 盘',
    );
    final originalCreatedAt = original.createdAt;
    await db.addCustomFood(original.toCompanion(false));
    final existing = await db.getFoodById('custom-1');

    now = DateTime(2026, 1, 16, 8);
    final edited = await createFood(name: '番茄炒蛋（少油）', existing: existing);

    expect(edited.id, 'custom-1');
    expect(edited.name, '番茄炒蛋（少油）');
    expect(edited.caloriesPer100g, 180);
    expect(edited.source, 'custom');
    expect(edited.isCustom, isTrue);
    expect(edited.createdAt, originalCreatedAt);
    expect(edited.updatedAt, now);
  });

  test('delete and restore preserve the food row', () async {
    final food = makeFood(
      id: 'custom-1',
      name: '番茄炒蛋',
      source: 'custom',
      isCustom: true,
    );
    await db.addCustomFood(food.toCompanion(false));

    await repository.deleteFood('custom-1');
    expect(await db.getFoodById('custom-1'), isNull);

    await repository.restoreFood(food);
    final restored = await db.getFoodById('custom-1');
    expect(restored?.name, food.name);
    expect(restored?.caloriesPer100g, food.caloriesPer100g);
    expect(restored?.source, 'custom');
  });
}
