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

@TableIndex(name: 'idx_foods_name', columns: {#name})
@TableIndex(name: 'idx_foods_category', columns: {#category})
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
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'idx_meal_entries_eaten_at', columns: {#eatenAt})
@TableIndex(name: 'idx_meal_entries_food_id', columns: {#foodId})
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

@TableIndex(name: 'idx_weight_logs_logged_at', columns: {#loggedAt})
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
  DateTimeColumn get updatedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Persisted achievement records for goal-progress milestones.
///
/// Weight milestones use deterministic ids (`weight-25`, `weight-50`, ...) so
/// syncing is idempotent and each node keeps its first-achieved date/weight
/// even if later logs rebound.
class GoalMilestones extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text().withDefault(const Constant('weight'))();
  IntColumn get percent => integer()();
  TextColumn get label => text()();
  RealColumn get targetWeightKg => real()();
  RealColumn get achievedWeightKg => real()();
  RealColumn get goalWeightKg => real()();
  DateTimeColumn get achievedAt => dateTime()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// A weight-loss plan/phase. At most one row is active; starting a new plan
/// marks the previous one inactive and keeps it as history.
///
/// Targets are snapshotted on the plan so historical plans still show the
/// calorie/macro plan they were started with even after later target edits.
class WeightPlans extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  RealColumn get startWeightKg => real()();
  RealColumn get goalWeightKg => real()();
  RealColumn get weeklyRateKg => real()();
  TextColumn get activityLevel => text()();
  IntColumn get calories => integer()();
  RealColumn get proteinG => real()();
  RealColumn get fatG => real()();
  RealColumn get carbsG => real()();
  IntColumn get sodiumMg => integer()();
  IntColumn get dailyDeficit => integer()();
  DateTimeColumn get startAt => dateTime()();
  DateTimeColumn get endedAt => dateTime().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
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
