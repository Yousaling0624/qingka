import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import '../providers.dart' show clockProvider, databaseProvider;
import '../services/barcode_food_service.dart';

final foodRepositoryProvider = Provider<FoodRepository>((ref) {
  return FoodRepository(ref.watch(databaseProvider), ref.watch(clockProvider));
});

class CustomFoodSaveResult {
  const CustomFoodSaveResult.saved({
    required Food this.food,
    required this.created,
  }) : duplicate = null;

  const CustomFoodSaveResult.duplicate({required Food this.duplicate})
    : food = null,
      created = false;

  final Food? food;
  final Food? duplicate;
  final bool created;
}

class FoodRepository {
  FoodRepository(this._db, this.clock);

  static const _uuid = Uuid();

  final AppDatabase _db;
  final DateTime Function() clock;

  Future<Food?> getById(String id) => _db.getFoodById(id);

  Future<Food?> findByName(String name) => _db.findFoodByName(name);

  Future<CustomFoodSaveResult> saveCustomFood({
    Food? existing,
    String? barcode = '',
    required String name,
    required String category,
    required double caloriesPer100g,
    required double proteinPer100g,
    required double fatPer100g,
    required double carbsPer100g,
    required double sodiumPer100g,
    required double defaultPortionGrams,
    required String portionLabel,
    required String unitsJson,
  }) async {
    final normalizedBarcode = barcode == null
        ? ''
        : BarcodeFoodService.normalizeBarcode(barcode);
    final targetId =
        existing?.id ??
        (normalizedBarcode.isNotEmpty
            ? BarcodeFoodService.foodIdFor(normalizedBarcode)
            : _uuid.v4());
    final duplicate = await _db.findFoodByName(name);
    final isBarcodeBinding = normalizedBarcode.isNotEmpty && existing == null;
    if (duplicate != null && duplicate.id != targetId && !isBarcodeBinding) {
      return CustomFoodSaveResult.duplicate(duplicate: duplicate);
    }

    final now = clock();
    if (existing == null) {
      await _db.updateFood(
        FoodsCompanion.insert(
          id: targetId,
          name: name,
          pinyin: const Value(''),
          category: category,
          caloriesPer100g: caloriesPer100g,
          proteinPer100g: proteinPer100g,
          fatPer100g: fatPer100g,
          carbsPer100g: carbsPer100g,
          sodiumPer100g: sodiumPer100g,
          defaultPortionGrams: Value(defaultPortionGrams),
          portionLabel: Value(portionLabel),
          unitsJson: Value(unitsJson),
          source: const Value('custom'),
          isCustom: const Value(true),
          createdAt: Value(now),
          updatedAt: Value(now),
        ),
      );
    } else {
      await _db.patchFood(
        existing.id,
        FoodsCompanion(
          name: Value(name),
          category: Value(category),
          caloriesPer100g: Value(caloriesPer100g),
          proteinPer100g: Value(proteinPer100g),
          fatPer100g: Value(fatPer100g),
          carbsPer100g: Value(carbsPer100g),
          sodiumPer100g: Value(sodiumPer100g),
          defaultPortionGrams: Value(defaultPortionGrams),
          portionLabel: Value(portionLabel),
          unitsJson: Value(unitsJson),
          updatedAt: Value(now),
        ),
      );
    }
    final saved = await _db.getFoodById(targetId);
    if (saved == null) {
      throw StateError('保存后的食物不存在');
    }
    return CustomFoodSaveResult.saved(food: saved, created: existing == null);
  }

  Future<void> deleteFood(String id) => _db.deleteFood(id);

  Future<void> restoreFood(Food food) =>
      _db.updateFood(food.toCompanion(false));
}
