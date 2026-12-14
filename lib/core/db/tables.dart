import 'package:drift/drift.dart';

class Profiles extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get sex => text()(); // male / female
  IntColumn get birthYear => integer()();
  RealColumn get heightCm => real()();
  RealColumn get weightKg => real()();
  RealColumn get goalWeightKg => real()();
  TextColumn get activityLevel => text()();
  RealColumn get weeklyRateKg => real()();
  BoolColumn get onboardingDone =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

class Targets extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get calories => integer()();
  RealColumn get proteinG => real()();
  RealColumn get fatG => real()();
  RealColumn get carbsG => real()();
  IntColumn get sodiumMg => integer()();
  BoolColumn get manual => boolean().withDefault(const Constant(false))();
  DateTimeColumn get effectiveFrom =>
      dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

class Foods extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get pinyin => text().withDefault(const Constant(''))();
  TextColumn get category => text()();
  RealColumn get caloriesPer100g => real()();
  RealColumn get proteinPer100g => real()();
  RealColumn get fatPer100g => real()();
  RealColumn get carbsPer100g => real()();
  RealColumn get sodiumPer100g => real()();
  RealColumn get defaultPortionGrams =>
      real().withDefault(const Constant(100))();
  TextColumn get portionLabel => text().withDefault(const Constant('100g'))();

  /// JSON array of `{label, grams}`, e.g. `[{"label":"个","grams":50}]`.
  /// Empty means gram-only (or a legacy unit derived from [portionLabel]).
  TextColumn get unitsJson => text().withDefault(const Constant('[]'))();
  TextColumn get source => text().withDefault(const Constant('curated'))();
  BoolColumn get isCustom => boolean().withDefault(const Constant(false))();

  /// EAN/UPC barcode for packaged foods (Open Food Facts layer). Nullable for
  /// library and custom foods that were not created from a scan.
  TextColumn get barcode => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

class MealEntries extends Table {
  TextColumn get id => text()();
  DateTimeColumn get eatenAt => dateTime()();
  TextColumn get mealType => text()(); // breakfast / lunch / dinner / snack
  TextColumn get foodId => text().nullable()();
  TextColumn get name => text()();
  RealColumn get grams => real()();

  /// Snapshot of the unit used at logging time, so history can render
  /// "1.5个 · 75 g" even if the food is later edited or deleted.
  TextColumn get unitLabel => text().withDefault(const Constant(''))();
  RealColumn get unitGrams => real().nullable()();
  RealColumn get unitAmount => real().nullable()();
  RealColumn get calories => real()();
  RealColumn get proteinG => real()();
  RealColumn get fatG => real()();
  RealColumn get carbsG => real()();
  RealColumn get sodiumMg => real()();
  TextColumn get photoPath => text().nullable()();
  RealColumn get aiConfidence => real().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

class WeightLogs extends Table {
  TextColumn get id => text()();
  RealColumn get weightKg => real()();
  DateTimeColumn get loggedAt => dateTime()();
  TextColumn get note => text().withDefault(const Constant(''))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

class HealthSamples extends Table {
  DateTimeColumn get day => dateTime()();
  RealColumn get activeCalories => real().withDefault(const Constant(0))();
  RealColumn get totalCalories => real().withDefault(const Constant(0))();
  IntColumn get steps => integer().withDefault(const Constant(0))();
  TextColumn get source => text()();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {day};
}

class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

class FastingSessions extends Table {
  TextColumn get id => text()();
  DateTimeColumn get startAt => dateTime()();
  DateTimeColumn get endAt => dateTime().nullable()();
  IntColumn get targetHours => integer().withDefault(const Constant(16))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// Multi-ingredient recipes. Nutrition columns are per serving so the list and
/// logging flow do not need to join ingredients.
class Recipes extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  IntColumn get servings => integer().withDefault(const Constant(1))();
  RealColumn get caloriesPerServing => real()();
  RealColumn get proteinPerServing => real()();
  RealColumn get fatPerServing => real()();
  RealColumn get carbsPerServing => real()();
  RealColumn get sodiumPerServing => real()();

  /// `custom` for rows built in the editor, `imported` for JSON imports.
  TextColumn get source => text().withDefault(const Constant('custom'))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// One ingredient line of a recipe. Nutrition is an absolute snapshot for the
/// listed [grams], so editing or deleting a library food does not change an
/// existing recipe.
class RecipeIngredients extends Table {
  TextColumn get id => text()();
  TextColumn get recipeId => text()();
  TextColumn get foodId => text().nullable()();
  TextColumn get name => text()();
  RealColumn get grams => real()();
  RealColumn get calories => real()();
  RealColumn get proteinG => real()();
  RealColumn get fatG => real()();
  RealColumn get carbsG => real()();
  RealColumn get sodiumMg => real()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}
