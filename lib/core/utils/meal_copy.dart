import 'package:drift/drift.dart' show Value;

import '../db/app_database.dart';
import 'dates.dart';

/// Snapshot copy of [entry] placed at [eatenAt] under [mealType]. Nutrition,
/// portion and unit snapshot are kept exactly as logged so later edits to the
/// food row never change what gets re-recorded.
MealEntriesCompanion copyEntryAs({
  required MealEntry entry,
  required String id,
  required DateTime eatenAt,
  required String mealType,
}) {
  return MealEntriesCompanion.insert(
    id: id,
    eatenAt: eatenAt,
    mealType: mealType,
    foodId: Value(entry.foodId),
    name: entry.name,
    grams: entry.grams,
    unitLabel: Value(entry.unitLabel),
    unitGrams: Value(entry.unitGrams),
    unitAmount: Value(entry.unitAmount),
    calories: entry.calories,
    proteinG: entry.proteinG,
    fatG: entry.fatG,
    carbsG: entry.carbsG,
    sodiumMg: entry.sodiumMg,
    photoPath: Value(entry.photoPath),
    aiConfidence: Value(entry.aiConfidence),
  );
}

/// Copies [entry] to [targetDay], keeping its original time of day and meal.
MealEntriesCompanion copyEntryToDay(
  MealEntry entry,
  DateTime targetDay, {
  required String newId,
}) {
  final target = startOfDay(targetDay);
  final time = entry.eatenAt;
  final eatenAt = DateTime(
    target.year,
    target.month,
    target.day,
    time.hour,
    time.minute,
    time.second,
    time.millisecond,
    time.microsecond,
  );
  return copyEntryAs(
    entry: entry,
    id: newId,
    eatenAt: eatenAt,
    mealType: entry.mealType,
  );
}

/// "再记一次": copies [entry] to today at [now], keeping its meal slot.
MealEntriesCompanion repeatEntryToday(
  MealEntry entry,
  DateTime now, {
  required String newId,
}) {
  return copyEntryAs(
    entry: entry,
    id: newId,
    eatenAt: now,
    mealType: entry.mealType,
  );
}
