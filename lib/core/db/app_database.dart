import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:uuid/uuid.dart';

import '../data/meal_combos.dart';
import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    Profiles,
    Targets,
    Foods,
    MealEntries,
    WeightLogs,
    HealthSamples,
    AppSettings,
    FastingSessions,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'qingka'));

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async => m.createAll(),
    onUpgrade: (m, from, to) async {
      // v1 是初始 schema，没有历史迁移步骤。
      // 提升 schemaVersion 时必须在这里补上 from -> to 的增量迁移；
      // 抛错比静默使用缺少列/表的旧库更安全。
      throw UnsupportedError('缺少数据库迁移：v$from -> v$to');
    },
  );

  /// Seeds the base food library on a fresh database and adds any whole-meal
  /// combos that are missing from an existing one.
  ///
  /// Existing installs must receive new combo rows without re-adding curated
  /// foods the user deliberately deleted, so the JSON is only loaded when the
  /// table is empty; combos are always merged in by name.
  Future<void> seedIfNeeded() async {
    final existing = await select(foods).get();
    final existingNames = {for (final food in existing) food.name};
    final rows = <FoodsCompanion>[];
    const uuid = Uuid();

    if (existing.isEmpty) {
      final raw = await rootBundle.loadString('assets/seed_foods.json');
      final list = jsonDecode(raw) as List<dynamic>;
      for (final item in list) {
        final data = item as Map<String, dynamic>;
        final name = data['name'] as String;
        if (!existingNames.add(name)) continue;
        rows.add(
          FoodsCompanion.insert(
            id: uuid.v4(),
            name: name,
            pinyin: Value(data['pinyin'] as String? ?? ''),
            category: data['category'] as String,
            caloriesPer100g: (data['calories'] as num).toDouble(),
            proteinPer100g: (data['protein'] as num).toDouble(),
            fatPer100g: (data['fat'] as num).toDouble(),
            carbsPer100g: (data['carbs'] as num).toDouble(),
            sodiumPer100g: (data['sodium'] as num?)?.toDouble() ?? 0,
            defaultPortionGrams: Value(
              (data['portionGrams'] as num?)?.toDouble() ?? 100,
            ),
            portionLabel: Value(data['portionLabel'] as String? ?? '100g'),
            source: Value(data['source'] as String? ?? 'curated'),
          ),
        );
      }
    }

    for (final combo in mealCombos) {
      if (!existingNames.add(combo.name)) continue;
      rows.add(
        FoodsCompanion.insert(
          id: uuid.v4(),
          name: combo.name,
          pinyin: Value(combo.pinyin),
          category: combo.category,
          caloriesPer100g: combo.caloriesPer100g,
          proteinPer100g: combo.proteinPer100g,
          fatPer100g: combo.fatPer100g,
          carbsPer100g: combo.carbsPer100g,
          sodiumPer100g: combo.sodiumPer100g,
          defaultPortionGrams: Value(combo.portionGrams),
          portionLabel: Value(combo.portionLabel),
          source: const Value('estimate'),
          isCustom: const Value(false),
        ),
      );
    }

    if (rows.isEmpty) return;
    await batch((batch) => batch.insertAll(foods, rows));
  }

  // ---------- profile ----------

  Stream<Profile?> watchProfile() =>
      (select(profiles)..limit(1)).watchSingleOrNull();

  Future<Profile?> getProfile() =>
      (select(profiles)..limit(1)).getSingleOrNull();

  Future<void> saveProfile(ProfilesCompanion profile) async {
    await into(profiles).insertOnConflictUpdate(
      profile.copyWith(id: const Value(1), updatedAt: Value(DateTime.now())),
    );
  }

  /// 只更新体重，不触碰其他资料字段（saveProfile 需要完整资料）。
  Future<void> updateProfileWeight(double weightKg) async {
    await (update(profiles)..where((t) => t.id.equals(1))).write(
      ProfilesCompanion(
        weightKg: Value(weightKg),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  // ---------- targets ----------

  Stream<Target?> watchLatestTarget() =>
      (select(targets)
            ..orderBy([
              (t) => OrderingTerm.desc(t.effectiveFrom),
              (t) => OrderingTerm.desc(t.id),
            ])
            ..limit(1))
          .watchSingleOrNull();

  Future<Target?> getLatestTarget() =>
      (select(targets)
            ..orderBy([
              (t) => OrderingTerm.desc(t.effectiveFrom),
              (t) => OrderingTerm.desc(t.id),
            ])
            ..limit(1))
          .getSingleOrNull();

  Future<void> addTarget(TargetsCompanion target) =>
      into(targets).insert(target);

  // ---------- foods ----------

  Stream<List<Food>> watchFoods({
    String query = '',
    Iterable<String> alsoNames = const [],
  }) {
    final q = query.trim();
    final names = alsoNames
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList();
    final sel = select(foods);
    if (q.isNotEmpty || names.isNotEmpty) {
      sel.where((f) {
        var predicate = f.name.equals(names.isEmpty ? q : names.first);
        if (q.isNotEmpty) {
          predicate = predicate | f.name.like('%$q%') | f.pinyin.like('%$q%');
        }
        for (final name in names.skip(1)) {
          predicate = predicate | f.name.equals(name);
        }
        return predicate;
      });
    }
    sel.orderBy([
      (f) => OrderingTerm.asc(f.category),
      (f) => OrderingTerm.asc(f.name),
    ]);
    return sel.watch();
  }

  Future<List<Food>> getAllFoods() => select(foods).get();

  /// Exact (trimmed) name lookup used when importing recognized dishes and
  /// resolving a typed dish name against the local library.
  Future<Food?> findFoodByName(String name) {
    final query = name.trim();
    if (query.isEmpty) return Future.value(null);
    final statement = select(foods)..where((f) => f.name.equals(query));
    statement.limit(1);
    return statement.getSingleOrNull();
  }

  Future<void> addCustomFood(FoodsCompanion food) => into(foods).insert(food);

  Future<void> updateFood(FoodsCompanion food) =>
      into(foods).insertOnConflictUpdate(food);

  // ---------- meal entries ----------

  Stream<List<MealEntry>> watchEntriesForDay(DateTime day) {
    final start = DateTime(day.year, day.month, day.day);
    final end = start.add(const Duration(days: 1));
    return (select(mealEntries)
          ..where(
            (e) =>
                e.eatenAt.isBiggerOrEqualValue(start) &
                e.eatenAt.isSmallerThanValue(end),
          )
          ..orderBy([(e) => OrderingTerm.asc(e.eatenAt)]))
        .watch();
  }

  Stream<List<MealEntry>> watchEntriesBetween(DateTime start, DateTime end) =>
      (select(mealEntries)
            ..where(
              (e) =>
                  e.eatenAt.isBiggerOrEqualValue(start) &
                  e.eatenAt.isSmallerThanValue(end),
            )
            ..orderBy([(e) => OrderingTerm.asc(e.eatenAt)]))
          .watch();

  Future<List<MealEntry>> getEntriesBetween(DateTime start, DateTime end) =>
      (select(mealEntries)
            ..where(
              (e) =>
                  e.eatenAt.isBiggerOrEqualValue(start) &
                  e.eatenAt.isSmallerThanValue(end),
            )
            ..orderBy([(e) => OrderingTerm.asc(e.eatenAt)]))
          .get();

  Future<void> addMealEntry(MealEntriesCompanion entry) =>
      into(mealEntries).insert(entry);

  Future<void> deleteMealEntry(String id) =>
      (delete(mealEntries)..where((e) => e.id.equals(id))).go();

  Future<void> updateMealEntry(String id, MealEntriesCompanion patch) =>
      (update(mealEntries)..where((e) => e.id.equals(id))).write(
        patch.copyWith(updatedAt: Value(DateTime.now())),
      );

  // ---------- weight ----------

  Stream<List<WeightLog>> watchWeightLogs() => (select(
    weightLogs,
  )..orderBy([(w) => OrderingTerm.asc(w.loggedAt)])).watch();

  Future<void> addWeightLog(WeightLogsCompanion log) =>
      into(weightLogs).insert(log);

  Future<void> deleteWeightLog(String id) =>
      (delete(weightLogs)..where((w) => w.id.equals(id))).go();

  // ---------- health ----------

  Stream<HealthSample?> watchHealthSample(DateTime day) {
    final start = DateTime(day.year, day.month, day.day);
    return (select(
      healthSamples,
    )..where((h) => h.day.equals(start))).watchSingleOrNull();
  }

  Future<HealthSample?> getHealthSample(DateTime day) {
    final start = DateTime(day.year, day.month, day.day);
    return (select(
      healthSamples,
    )..where((h) => h.day.equals(start))).getSingleOrNull();
  }

  Stream<List<HealthSample>> watchHealthSamples(DateTime start, DateTime end) =>
      (select(healthSamples)
            ..where(
              (h) =>
                  h.day.isBiggerOrEqualValue(start) &
                  h.day.isSmallerThanValue(end),
            )
            ..orderBy([(h) => OrderingTerm.asc(h.day)]))
          .watch();

  Future<List<HealthSample>> getHealthSamplesBetween(
    DateTime start,
    DateTime end,
  ) =>
      (select(healthSamples)
            ..where(
              (h) =>
                  h.day.isBiggerOrEqualValue(start) &
                  h.day.isSmallerThanValue(end),
            )
            ..orderBy([(h) => OrderingTerm.asc(h.day)]))
          .get();

  Future<void> upsertHealthSample(HealthSamplesCompanion sample) =>
      into(healthSamples).insertOnConflictUpdate(sample);

  // ---------- settings ----------

  Stream<String?> watchSetting(String key) =>
      (select(appSettings)..where((s) => s.key.equals(key)))
          .watchSingleOrNull()
          .map((row) => row?.value);

  Future<String?> getSetting(String key) async {
    final row = await (select(
      appSettings,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setSetting(String key, String value) => into(
    appSettings,
  ).insertOnConflictUpdate(AppSettingsCompanion.insert(key: key, value: value));

  Stream<Map<String, String>> watchAllSettings() =>
      select(appSettings)
          .watch()
          .map((rows) => {for (final row in rows) row.key: row.value});

  // ---------- fasting ----------

  Stream<FastingSession?> watchOpenFastingSession() =>
      (select(fastingSessions)
            ..where((f) => f.endAt.isNull())
            ..orderBy([(f) => OrderingTerm.desc(f.startAt)])
            ..limit(1))
          .watchSingleOrNull();

  Future<void> startFasting(FastingSessionsCompanion session) =>
      into(fastingSessions).insert(session);

  Future<void> endFasting(String id) =>
      (update(fastingSessions)..where((f) => f.id.equals(id))).write(
        FastingSessionsCompanion(endAt: Value(DateTime.now())),
      );

  // ---------- maintenance ----------

  Future<void> clearAllData() => transaction(_deleteAllRows);

  Future<void> _deleteAllRows() async {
    await delete(mealEntries).go();
    await delete(weightLogs).go();
    await delete(healthSamples).go();
    await delete(fastingSessions).go();
    await delete(appSettings).go();
    await delete(targets).go();
    await delete(profiles).go();
    await delete(foods).go();
  }

  /// Replaces all local data with a decoded backup in one transaction.
  ///
  /// Clearing and inserting must share the same transaction: if any insert
  /// fails, Drift rolls the whole operation back and the previous data stays
  /// intact instead of leaving the user with an empty database.
  Future<void> replaceAllData({
    required Profile profile,
    required List<Target> targetRows,
    required List<Food> foodRows,
    required List<MealEntry> entryRows,
    required List<WeightLog> weightRows,
    required List<HealthSample> healthRows,
    required List<AppSetting> settingRows,
    required List<FastingSession> fastingRows,
  }) async {
    await transaction(() async {
      await _deleteAllRows();
      await into(profiles).insert(profile.copyWith(id: 1));
      await batch((batch) {
        batch.insertAll(targets, targetRows);
        batch.insertAll(foods, foodRows);
        batch.insertAll(mealEntries, entryRows);
        batch.insertAll(weightLogs, weightRows);
        batch.insertAll(healthSamples, healthRows);
        batch.insertAll(appSettings, settingRows);
        batch.insertAll(fastingSessions, fastingRows);
      });
    });
  }
}
