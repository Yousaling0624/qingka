import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import '../models/food_units.dart';
import '../models/models.dart';
import '../providers.dart' show clockProvider, databaseProvider;
import '../services/food_library_service.dart';
import '../services/photo_crop_service.dart';
import '../utils/dates.dart';
import '../utils/meal_copy.dart';

final mealLogRepositoryProvider = Provider<MealLogRepository>((ref) {
  return MealLogRepository(
    ref.watch(databaseProvider),
    ref.watch(clockProvider),
  );
});

class MealLogRepository {
  MealLogRepository(this._db, this.clock);

  static const _uuid = Uuid();

  final AppDatabase _db;
  final DateTime Function() clock;

  DateTime eatenAtFor(DateTime day, String mealType) {
    return _eatenAtFor(day, mealType, clock());
  }

  static DateTime _eatenAtFor(DateTime day, String mealType, DateTime now) {
    if (isSameDay(day, now)) return now;
    final hour = switch (mealType) {
      'breakfast' => 8,
      'lunch' => 12,
      'dinner' => 18,
      _ => 15,
    };
    return DateTime(day.year, day.month, day.day, hour);
  }

  Future<String> repeatEntryToday(MealEntry entry) async {
    final now = clock();
    final id = _uuid.v4();
    await _db.addMealEntry(
      _stamped(
        copyEntryAs(
          entry: entry,
          id: id,
          eatenAt: now,
          mealType: entry.mealType,
        ),
        now,
      ),
    );
    return id;
  }

  Future<String> repeatEntryOnDay(
    MealEntry entry, {
    required DateTime day,
    required String mealType,
  }) async {
    final now = clock();
    final id = _uuid.v4();
    await _db.addMealEntry(
      _stamped(
        copyEntryAs(
          entry: entry,
          id: id,
          eatenAt: _eatenAtFor(day, mealType, now),
          mealType: mealType,
        ),
        now,
      ),
    );
    return id;
  }

  Future<List<String>> copyEntriesToDay(
    Iterable<MealEntry> entries,
    DateTime targetDay,
  ) async {
    final now = clock();
    final ids = <String>[];
    final copies = <MealEntriesCompanion>[];
    for (final entry in entries) {
      final id = _uuid.v4();
      ids.add(id);
      copies.add(_stamped(copyEntryToDay(entry, targetDay, newId: id), now));
    }
    await _db.addMealEntries(copies);
    return ids;
  }

  Future<String> logFoodPortion({
    required Food food,
    required DateTime eatenAt,
    required String mealType,
    required double grams,
    FoodUnit? unit,
    double? unitAmount,
  }) async {
    final now = clock();
    final id = _uuid.v4();
    final ratio = grams / 100;
    await _db.addMealEntry(
      MealEntriesCompanion.insert(
        id: id,
        eatenAt: eatenAt,
        mealType: mealType,
        foodId: Value(food.id),
        name: food.name,
        grams: grams,
        unitLabel: Value(unit?.label ?? ''),
        unitGrams: Value<double?>(unit?.grams),
        unitAmount: Value<double?>(unit == null ? null : unitAmount),
        calories: food.caloriesPer100g * ratio,
        proteinG: food.proteinPer100g * ratio,
        fatG: food.fatPer100g * ratio,
        carbsG: food.carbsPer100g * ratio,
        sodiumMg: food.sodiumPer100g * ratio,
        createdAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    return id;
  }

  Future<void> logRecommendation(
    MealRecommendation recommendation, {
    required String mealType,
  }) async {
    final now = clock();
    for (final item in recommendation.items) {
      await _db.addMealEntry(
        MealEntriesCompanion.insert(
          id: _uuid.v4(),
          eatenAt: now,
          mealType: mealType,
          foodId: Value(item.food.id),
          name: item.food.name,
          grams: item.grams,
          calories: item.calories,
          proteinG: item.proteinG,
          fatG: item.fatG,
          carbsG: item.carbsG,
          sodiumMg: item.sodiumMg,
          createdAt: Value(now),
          updatedAt: Value(now),
        ),
      );
    }
  }

  Future<void> recordPhotoItems({
    required List<AiFoodItem> items,
    required DateTime eatenAt,
    required String mealType,
    required bool mock,
    required FoodLibraryService library,
    String? fallbackPhotoPath,
    Future<String?> Function(String sourcePath)? persistPhoto,
  }) async {
    // Copy the camera/gallery cache file into app support once per meal save
    // so cleared temp caches do not orphan saved records or training data.
    String? persistedOriginal = fallbackPhotoPath;
    if (!mock && fallbackPhotoPath != null && fallbackPhotoPath.isNotEmpty) {
      final persister =
          persistPhoto ?? PhotoCropService(clock: clock).persistOriginalPhoto;
      try {
        persistedOriginal =
            await persister(fallbackPhotoPath) ?? fallbackPhotoPath;
      } catch (_) {
        persistedOriginal = fallbackPhotoPath;
      }
    }
    final fallback = persistedOriginal;
    return _recordRecognizedItems(
      items: items,
      eatenAt: eatenAt,
      mealType: mealType,
      mock: mock,
      library: library,
      includeUnitSnapshot: true,
      photoPathFor: (item) => item.photoPath ?? fallback,
    );
  }

  Future<void> recordDescribedItems({
    required List<AiFoodItem> items,
    required DateTime eatenAt,
    required String mealType,
    required bool mock,
    required FoodLibraryService library,
  }) {
    return _recordRecognizedItems(
      items: items,
      eatenAt: eatenAt,
      mealType: mealType,
      mock: mock,
      library: library,
      includeUnitSnapshot: true,
    );
  }

  Future<void> _recordRecognizedItems({
    required List<AiFoodItem> items,
    required DateTime eatenAt,
    required String mealType,
    required bool mock,
    required FoodLibraryService library,
    required bool includeUnitSnapshot,
    String? Function(AiFoodItem item)? photoPathFor,
  }) async {
    final now = clock();
    await _db.transaction(() async {
      for (final item in items) {
        String? foodId;
        try {
          if (item.foodId != null && item.foodId!.isNotEmpty) {
            foodId = item.foodId;
          } else if (item.logOnly || item.fromLibrary) {
            foodId = item.fromLibrary
                ? (await _db.findFoodByName(item.name))?.id
                : null;
          } else {
            foodId = mock
                ? (await _db.findFoodByName(item.name))?.id
                : await library.ensureFood(item);
          }
        } catch (_) {}
        final unitLabel = item.unit?.trim() ?? '';
        final quantity = item.quantity;
        final hasUnit =
            includeUnitSnapshot &&
            unitLabel.isNotEmpty &&
            quantity != null &&
            quantity > 0;
        await _db.addMealEntry(
          MealEntriesCompanion.insert(
            id: _uuid.v4(),
            eatenAt: eatenAt,
            mealType: mealType,
            foodId: Value(foodId),
            name: item.name,
            grams: item.grams,
            unitLabel: Value(hasUnit ? unitLabel : ''),
            unitGrams: Value<double?>(hasUnit ? item.grams / quantity : null),
            unitAmount: Value<double?>(hasUnit ? quantity : null),
            calories: item.calories,
            proteinG: item.proteinG,
            fatG: item.fatG,
            carbsG: item.carbsG,
            sodiumMg: item.sodiumMg,
            photoPath: Value(photoPathFor?.call(item)),
            aiConfidence: Value(item.confidence),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
      }
    });
  }

  Future<void> updateEntry({
    required String entryId,
    required double grams,
    required String unitLabel,
    double? unitGrams,
    double? unitAmount,
    required double calories,
    required double proteinG,
    required double fatG,
    required double carbsG,
    required double sodiumMg,
  }) async {
    await (_db.update(
      _db.mealEntries,
    )..where((entry) => entry.id.equals(entryId))).write(
      MealEntriesCompanion(
        grams: Value(grams),
        unitLabel: Value(unitLabel),
        unitGrams: Value(unitGrams),
        unitAmount: Value(unitAmount),
        calories: Value(calories),
        proteinG: Value(proteinG),
        fatG: Value(fatG),
        carbsG: Value(carbsG),
        sodiumMg: Value(sodiumMg),
        updatedAt: Value(clock()),
      ),
    );
  }

  Future<void> deleteEntry(String id) => _db.deleteMealEntry(id);

  Future<void> deleteEntries(Iterable<String> ids) =>
      _db.deleteMealEntries(ids);

  Future<void> restoreEntry(MealEntry entry) => _db
      .into(_db.mealEntries)
      .insertOnConflictUpdate(entry.toCompanion(false));

  static MealEntriesCompanion _stamped(
    MealEntriesCompanion entry,
    DateTime now,
  ) {
    return entry.copyWith(createdAt: Value(now), updatedAt: Value(now));
  }
}
