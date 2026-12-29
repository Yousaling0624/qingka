import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:uuid/uuid.dart';

import '../data/meal_combos.dart';
import '../models/food_units.dart';
import '../models/models.dart';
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
    GoalMilestones,
    WeightPlans,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      super(driftDatabase(name: 'qingka'));

  /// In-memory database for unit and widget tests that exercise writes.
  AppDatabase.forTesting(super.e, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  @override
  int get schemaVersion => 6;

  static const _indexStatements = [
    'CREATE INDEX IF NOT EXISTS idx_foods_name ON foods (name)',
    'CREATE INDEX IF NOT EXISTS idx_foods_category ON foods (category)',
    'CREATE INDEX IF NOT EXISTS idx_meal_entries_eaten_at '
        'ON meal_entries (eaten_at)',
    'CREATE INDEX IF NOT EXISTS idx_meal_entries_food_id '
        'ON meal_entries (food_id)',
    'CREATE INDEX IF NOT EXISTS idx_weight_logs_logged_at '
        'ON weight_logs (logged_at)',
  ];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      for (final statement in _indexStatements) {
        await customStatement(statement);
      }
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        // v2 adds structured serving units and a unit snapshot on entries.
        // Defaults keep every existing row valid: unitsJson = '[]' falls back
        // to the legacy portionLabel, and old entries render as grams.
        await m.addColumn(foods, foods.unitsJson);
        await m.addColumn(mealEntries, mealEntries.unitLabel);
        await m.addColumn(mealEntries, mealEntries.unitGrams);
        await m.addColumn(mealEntries, mealEntries.unitAmount);
      }
      if (from < 3) {
        // v3 records goal-progress milestone achievements.
        await m.createTable(goalMilestones);
      }
      if (from < 4) {
        // v4 supports multiple weight-loss plans; existing installs get an
        // active plan backfilled from their profile on startup.
        await m.createTable(weightPlans);
      }
      if (from < 5) {
        // v5 adds indexes for date-range, name lookup and category sorting
        // queries over the growing food library and meal history.
        for (final statement in _indexStatements) {
          await customStatement(statement);
        }
      }
      if (from < 6) {
        // Nullable so legacy rows stay readable; any update stamps the row.
        await m.addColumn(appSettings, appSettings.updatedAt);
      }
      if (from > 6) {
        // 抛错比静默使用缺少列的旧库更安全。
        throw UnsupportedError('缺少数据库迁移：v$from -> v$to');
      }
    },
  );

  /// Version of the bundled food library. Bump this whenever
  /// `assets/seed_foods.json` changes so existing installs merge new rows
  /// once, while still letting users keep deleted foods deleted afterwards.
  static const currentFoodSeedVersion = 5;

  /// Version of the bundled whole-meal combos seeded into `foods`. Bump when
  /// `mealCombos` changes so existing installs merge new rows once.
  static const currentComboSeedVersion = 1;

  /// Seeds the base food library on a fresh database and merges new curated
  /// rows into existing installs.
  ///
  /// Custom/AI rows are never overwritten. Curated rows are refreshed with
  /// the latest nutrition/units because history stores its own snapshot and
  /// there is no UI for editing curated foods.
  Future<void> seedIfNeeded() async {
    final storedVersion =
        int.tryParse(await getSetting(SettingsKeys.foodSeedVersion) ?? '') ?? 0;
    final storedComboVersion =
        int.tryParse(
          await getSetting(SettingsKeys.foodComboSeedVersion) ?? '',
        ) ??
        0;
    final hasFoods =
        await (selectOnly(foods)
              ..addColumns([foods.id])
              ..limit(1))
            .getSingleOrNull() !=
        null;
    // Steady state: everything bundled has already been merged. Skip reading
    // the whole (now several-thousand-row) foods table on every launch.
    if (hasFoods &&
        storedVersion >= currentFoodSeedVersion &&
        storedComboVersion >= currentComboSeedVersion) {
      return;
    }
    if (storedVersion < currentFoodSeedVersion) {
      await stabilizeBundledFoodIds();
    }

    final existing = await select(foods).get();
    final existingByName = {for (final food in existing) food.name: food};
    final existingNames = existingByName.keys.toSet();
    final loadSeed = existing.isEmpty || storedVersion < currentFoodSeedVersion;
    final mergeCombos =
        existing.isEmpty || storedComboVersion < currentComboSeedVersion;
    final rows = <FoodsCompanion>[];
    final updates = <(String, FoodsCompanion)>[];

    if (loadSeed) {
      final raw = await rootBundle.loadString('assets/seed_foods.json');
      final list = jsonDecode(raw) as List<dynamic>;
      for (final item in list) {
        final data = item as Map<String, dynamic>;
        final name = data['name'] as String;
        final pinyin = data['pinyin'] as String? ?? '';
        final category = data['category'] as String;
        final unitsJson = _encodeSeedUnits(data['units']);
        final calories = (data['calories'] as num).toDouble();
        final protein = (data['protein'] as num).toDouble();
        final fat = (data['fat'] as num).toDouble();
        final carbs = (data['carbs'] as num).toDouble();
        final sodium = (data['sodium'] as num?)?.toDouble() ?? 0;
        final portionGrams = (data['portionGrams'] as num?)?.toDouble() ?? 100;
        final portionLabel = data['portionLabel'] as String? ?? '100g';
        final source = data['source'] as String? ?? 'curated';

        final current = existingByName[name];
        if (current == null) {
          if (!existingNames.add(name)) continue;
          rows.add(
            FoodsCompanion.insert(
              id: seededFoodId(name),
              name: name,
              pinyin: Value(pinyin),
              category: category,
              caloriesPer100g: calories,
              proteinPer100g: protein,
              fatPer100g: fat,
              carbsPer100g: carbs,
              sodiumPer100g: sodium,
              defaultPortionGrams: Value(portionGrams),
              portionLabel: Value(portionLabel),
              unitsJson: Value(unitsJson),
              source: Value(source),
            ),
          );
        } else if (_isBundledSource(current.source) &&
            _isBundledSource(source)) {
          final nextPinyin = data['pinyin'] as String? ?? current.pinyin;
          final changed =
              current.pinyin != nextPinyin ||
              current.category != category ||
              current.caloriesPer100g != calories ||
              current.proteinPer100g != protein ||
              current.fatPer100g != fat ||
              current.carbsPer100g != carbs ||
              current.sodiumPer100g != sodium ||
              current.defaultPortionGrams != portionGrams ||
              current.portionLabel != portionLabel ||
              current.unitsJson != unitsJson;
          if (!changed) continue;
          updates.add((
            current.id,
            FoodsCompanion(
              pinyin: Value(nextPinyin),
              category: Value(category),
              caloriesPer100g: Value(calories),
              proteinPer100g: Value(protein),
              fatPer100g: Value(fat),
              carbsPer100g: Value(carbs),
              sodiumPer100g: Value(sodium),
              defaultPortionGrams: Value(portionGrams),
              portionLabel: Value(portionLabel),
              unitsJson: Value(unitsJson),
              updatedAt: Value(_clock()),
            ),
          ));
        }
      }
    }

    if (mergeCombos) {
      for (final combo in mealCombos) {
        if (!existingNames.add(combo.name)) continue;
        rows.add(
          FoodsCompanion.insert(
            id: seededFoodId(combo.name),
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
            unitsJson: Value(
              encodeFoodUnits([
                FoodUnit(label: '份', grams: combo.portionGrams),
              ]),
            ),
            source: const Value('estimate'),
            isCustom: const Value(false),
          ),
        );
      }
    }

    if (rows.isNotEmpty || updates.isNotEmpty) {
      await batch((batch) {
        if (rows.isNotEmpty) batch.insertAll(foods, rows);
        for (final (id, patch) in updates) {
          batch.update(foods, patch, where: (f) => f.id.equals(id));
        }
      });
    }
    if (loadSeed) {
      await setSetting(
        SettingsKeys.foodSeedVersion,
        currentFoodSeedVersion.toString(),
      );
    }
    if (mergeCombos) {
      await setSetting(
        SettingsKeys.foodComboSeedVersion,
        currentComboSeedVersion.toString(),
      );
    }
  }

  static bool _isBundledSource(String source) =>
      source == 'curated' ||
      source == 'cnf' ||
      source == 'chain' ||
      source == 'estimate';

  static String seededFoodId(String name) =>
      const Uuid().v5(Namespace.url.value, 'qingka:food:$name');

  static bool isBundledFoodSource(String source) => _isBundledSource(source);

  static bool isBundledFood(Food food) =>
      !food.isCustom && _isBundledSource(food.source);

  /// Bundled rows whose name contains any of [tokens], used by
  /// `FoodNameMatcher` for brand-flavoured / reordered AI names.
  Future<List<Food>> findBundledFoodCandidates(
    List<String> tokens, {
    int limit = 600,
  }) {
    final valid = tokens
        .map((t) => t.trim())
        .where((t) => t.length >= 2)
        .take(120)
        .toList();
    if (valid.isEmpty) return Future.value(const []);
    final sel = select(foods)
      ..where((f) {
        Expression<bool>? predicate;
        for (final token in valid) {
          final like = f.name.like('%$token%');
          predicate = predicate == null ? like : predicate | like;
        }
        return f.source.isIn(const ['curated', 'cnf', 'chain', 'estimate']) &
            predicate!;
      })
      ..limit(limit);
    return sel.get();
  }

  /// Candidate rows for [FoodNameMatcher.matchTopK]: bundled foods plus
  /// user-created custom foods (never legacy `ai` guesses).
  Future<List<Food>> findMatchCandidates(
    List<String> tokens, {
    int limit = 600,
    bool includeCustom = true,
  }) {
    final valid = tokens
        .map((t) => t.trim())
        .where((t) => t.length >= 2)
        .take(120)
        .toList();
    if (valid.isEmpty) return Future.value(const []);
    final sel = select(foods)
      ..where((f) {
        Expression<bool>? predicate;
        for (final token in valid) {
          final like = f.name.like('%$token%');
          predicate = predicate == null ? like : predicate | like;
        }
        final sourceOk = includeCustom
            ? (f.source.isIn(const ['curated', 'cnf', 'chain', 'estimate']) |
                  f.isCustom.equals(true) |
                  f.source.equals('custom'))
            : f.source.isIn(const ['curated', 'cnf', 'chain', 'estimate']);
        return sourceOk & predicate!;
      })
      ..limit(limit);
    return sel.get();
  }

  /// Stable merge identity for bundled foods, and their own id for user data.
  static String foodIdentity(Food food) =>
      isBundledFood(food) ? seededFoodId(food.name) : food.id;

  static String stableFoodId(Food food) =>
      isBundledFood(food) ? seededFoodId(food.name) : food.id;

  static bool needsBundledIdNormalization(Food food) =>
      isBundledFood(food) && food.id != seededFoodId(food.name);

  /// Rewrites legacy random ids of bundled foods to deterministic ids and
  /// carries meal-history references along. Duplicate seed rows collapse into
  /// the newest row while user-owned foods are left untouched.
  Future<void> stabilizeBundledFoodIds() async {
    await transaction(() async {
      final rows = await select(foods).get();
      final byId = {for (final row in rows) row.id: row};
      final migrations = <Food>[];
      for (final row in rows) {
        if (!needsBundledIdNormalization(row)) continue;
        final target = byId[seededFoodId(row.name)];
        if (target != null &&
            (!isBundledFood(target) || target.name != row.name)) {
          continue;
        }
        migrations.add(row);
      }
      if (migrations.isEmpty) return;

      final byTarget = <String, List<Food>>{};
      for (final row in migrations) {
        byTarget.putIfAbsent(seededFoodId(row.name), () => []).add(row);
      }
      final idUpdates = <(String, String)>[];
      final upserts = <FoodsCompanion>[];
      final deleteIds = <String>[];
      final foodRemap = <String, String>{};
      for (final entry in byTarget.entries) {
        final targetId = entry.key;
        final oldRows = entry.value;
        final existingTarget = byId[targetId];
        for (final row in oldRows) {
          foodRemap[row.id] = targetId;
        }
        if (existingTarget == null && oldRows.length == 1) {
          idUpdates.add((oldRows.single.id, targetId));
          continue;
        }
        final winner = <Food>[?existingTarget, ...oldRows]
          ..sort((a, b) {
            final byTime = b.updatedAt.compareTo(a.updatedAt);
            if (byTime != 0) return byTime;
            return a.id.compareTo(b.id);
          });
        final oldIds = oldRows.map((row) => row.id).toList();
        if (existingTarget == null || winner.first.id != targetId) {
          upserts.add(winner.first.copyWith(id: targetId).toCompanion(true));
        }
        deleteIds.addAll(oldIds);
      }

      final entryRemaps = <(String, String)>[];
      for (final entry in await select(mealEntries).get()) {
        final foodId = entry.foodId;
        final targetId = foodId == null ? null : foodRemap[foodId];
        if (targetId != null) entryRemaps.add((entry.id, targetId));
      }

      await batch((batch) {
        for (final (oldId, targetId) in idUpdates) {
          batch.update(
            foods,
            FoodsCompanion(id: Value(targetId)),
            where: (row) => row.id.equals(oldId),
          );
        }
        if (upserts.isNotEmpty) {
          batch.insertAllOnConflictUpdate(foods, upserts);
        }
        for (var i = 0; i < deleteIds.length; i += 500) {
          final end = i + 500 < deleteIds.length ? i + 500 : deleteIds.length;
          final chunk = deleteIds.sublist(i, end);
          batch.deleteWhere(foods, (row) => row.id.isIn(chunk));
        }
        for (final (entryId, targetId) in entryRemaps) {
          batch.update(
            mealEntries,
            MealEntriesCompanion(foodId: Value(targetId)),
            where: (row) => row.id.equals(entryId),
          );
        }
      });
    });
  }

  static String _encodeSeedUnits(Object? raw) {
    if (raw is! List) return '[]';
    final units = <FoodUnit>[];
    for (final item in raw) {
      final unit = FoodUnit.tryParse(item);
      if (unit != null) units.add(unit);
    }
    return encodeFoodUnits(units);
  }

  // ---------- profile ----------

  Stream<Profile?> watchProfile() =>
      (select(profiles)..limit(1)).watchSingleOrNull();

  Future<Profile?> getProfile() =>
      (select(profiles)..limit(1)).getSingleOrNull();

  Future<void> saveProfile(ProfilesCompanion profile) async {
    await into(profiles).insertOnConflictUpdate(
      profile.copyWith(id: const Value(1), updatedAt: Value(_clock())),
    );
  }

  /// 只更新体重，不触碰其他资料字段（saveProfile 需要完整资料）。
  Future<void> updateProfileWeight(double weightKg) async {
    await (update(profiles)..where((t) => t.id.equals(1))).write(
      ProfilesCompanion(weightKg: Value(weightKg), updatedAt: Value(_clock())),
    );
  }

  /// Keeps the profile's current plan fields aligned when a plan is created,
  /// reset, or edited from the profile page.
  Future<void> updateProfilePlan({
    double? weightKg,
    double? goalWeightKg,
    double? weeklyRateKg,
    String? activityLevel,
  }) async {
    await (update(profiles)..where((t) => t.id.equals(1))).write(
      ProfilesCompanion(
        weightKg: weightKg == null ? const Value.absent() : Value(weightKg),
        goalWeightKg: goalWeightKg == null
            ? const Value.absent()
            : Value(goalWeightKg),
        weeklyRateKg: weeklyRateKg == null
            ? const Value.absent()
            : Value(weeklyRateKg),
        activityLevel: activityLevel == null
            ? const Value.absent()
            : Value(activityLevel),
        updatedAt: Value(_clock()),
      ),
    );
  }

  // ---------- weight plans ----------

  Stream<List<WeightPlan>> watchWeightPlans() =>
      (select(weightPlans)..orderBy([
            (p) => OrderingTerm.desc(p.isActive),
            (p) => OrderingTerm.desc(p.startAt),
            (p) => OrderingTerm.desc(p.createdAt),
          ]))
          .watch();

  Stream<WeightPlan?> watchActivePlan() =>
      (select(weightPlans)
            ..where((p) => p.isActive.equals(true))
            ..orderBy([
              (p) => OrderingTerm.desc(p.startAt),
              (p) => OrderingTerm.desc(p.createdAt),
            ])
            ..limit(1))
          .watchSingleOrNull();

  Future<List<WeightPlan>> getWeightPlans() =>
      (select(weightPlans)..orderBy([
            (p) => OrderingTerm.desc(p.isActive),
            (p) => OrderingTerm.desc(p.startAt),
          ]))
          .get();

  Future<WeightPlan?> getActivePlan() =>
      (select(weightPlans)
            ..where((p) => p.isActive.equals(true))
            ..orderBy([
              (p) => OrderingTerm.desc(p.startAt),
              (p) => OrderingTerm.desc(p.createdAt),
            ])
            ..limit(1))
          .getSingleOrNull();

  Future<void> insertWeightPlan(WeightPlansCompanion plan) =>
      into(weightPlans).insert(plan);

  Future<void> updateWeightPlan(String id, WeightPlansCompanion patch) =>
      (update(weightPlans)..where((p) => p.id.equals(id))).write(
        patch.copyWith(updatedAt: Value(_clock())),
      );

  Future<void> updateActiveWeightPlan(WeightPlansCompanion patch) =>
      (update(weightPlans)..where((p) => p.isActive.equals(true))).write(
        patch.copyWith(updatedAt: Value(_clock())),
      );

  Future<int> deactivateActivePlans(DateTime endedAt) =>
      (update(weightPlans)..where((p) => p.isActive.equals(true))).write(
        WeightPlansCompanion(
          isActive: const Value(false),
          endedAt: Value(endedAt),
          updatedAt: Value(_clock()),
        ),
      );

  Future<void> deleteWeightPlan(String id) =>
      (delete(weightPlans)..where((p) => p.id.equals(id))).go();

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

  /// Foods matching [ids], fetched in chunks to stay under SQLite's bound
  /// variable limit.
  Future<List<Food>> getFoodsByIds(Iterable<String> ids) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return const [];
    const chunkSize = 500;
    if (list.length <= chunkSize) {
      return (select(foods)..where((f) => f.id.isIn(list))).get();
    }
    final result = <Food>[];
    for (var i = 0; i < list.length; i += chunkSize) {
      final end = i + chunkSize > list.length ? list.length : i + chunkSize;
      final chunk = list.sublist(i, end);
      result.addAll(
        await (select(foods)..where((f) => f.id.isIn(chunk))).get(),
      );
    }
    return result;
  }

  /// Exact (trimmed) name lookup used when importing recognized dishes and
  /// resolving a typed dish name against the local library.
  Future<Food?> findFoodByName(String name) {
    final query = name.trim();
    if (query.isEmpty) return Future.value(null);
    final statement = select(foods)..where((f) => f.name.equals(query));
    statement.limit(1);
    return statement.getSingleOrNull();
  }

  /// Resolves [name] against the local library, allowing brand-prefixed
  /// entries such as `麦当劳巨无霸` to match `巨无霸`.
  ///
  /// Exact names always win. Otherwise bundled rows (`curated`, `cnf`,
  /// `chain`, `estimate`) whose base name ends with [name] match. A plain row
  /// (no `（规格）` suffix) wins over a sized variant, then the shortest name,
  /// so `巨无霸` picks `麦当劳巨无霸` rather than `麦当劳巨无霸（套餐）`.
  Future<Food?> findFoodByNameLoose(String name) async {
    final exact = await findFoodByName(name);
    if (exact != null) return exact;
    final rawQuery = name.trim().replaceAll(RegExp(r'\s+'), '');
    if (rawQuery.length < 2) return Future.value(null);
    final query = rawQuery.toLowerCase();
    final matches = await (select(
      foods,
    )..where((f) => f.name.like('%$rawQuery%'))).get();
    Food? bestPlain;
    Food? bestSized;
    for (final food in matches) {
      if (!_isBundledSource(food.source)) continue;
      final fullName = food.name;
      if (fullName.toLowerCase() == query) return food;
      final parenIndex = fullName.indexOf('（');
      final base = parenIndex >= 0
          ? fullName.substring(0, parenIndex)
          : fullName;
      if (base.length <= query.length || !base.toLowerCase().endsWith(query)) {
        continue;
      }
      if (parenIndex < 0) {
        if (bestPlain == null || _preferredMatch(food, bestPlain)) {
          bestPlain = food;
        }
      } else if (bestSized == null || _preferredMatch(food, bestSized)) {
        bestSized = food;
      }
    }
    return bestPlain ?? bestSized;
  }

  static bool _preferredMatch(Food candidate, Food current) {
    if (candidate.name.length != current.name.length) {
      return candidate.name.length < current.name.length;
    }
    return candidate.name.compareTo(current.name) < 0;
  }

  Future<Food?> getFoodById(String id) =>
      (select(foods)..where((f) => f.id.equals(id))).getSingleOrNull();

  Future<void> addCustomFood(FoodsCompanion food) => into(foods).insert(food);

  Future<void> updateFood(FoodsCompanion food) =>
      into(foods).insertOnConflictUpdate(food);

  /// Updates only the fields present in [patch], leaving creation metadata and
  /// ownership columns (source/isCustom/pinyin) untouched.
  Future<void> patchFood(String id, FoodsCompanion patch) =>
      (update(foods)..where((f) => f.id.equals(id))).write(patch);

  Future<void> deleteFood(String id) =>
      (delete(foods)..where((f) => f.id.equals(id))).go();

  /// Foods the user can manage: their own custom foods and AI-recognized rows.
  Stream<List<Food>> watchManageableFoods() {
    return (select(foods)
          ..where(
            (f) =>
                f.isCustom.equals(true) | f.source.isIn(const ['custom', 'ai']),
          )
          ..orderBy([
            (f) => OrderingTerm.desc(f.updatedAt),
            (f) => OrderingTerm.asc(f.name),
          ]))
        .watch();
  }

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

  /// Every meal entry, oldest first. Used by streak calculations that need
  /// more history than the 30-day trend window.
  Stream<List<MealEntry>> watchAllMealEntries() => (select(
    mealEntries,
  )..orderBy([(e) => OrderingTerm.asc(e.eatenAt)])).watch();

  Future<void> addMealEntries(Iterable<MealEntriesCompanion> entries) async {
    final rows = entries.toList();
    if (rows.isEmpty) return;
    await batch((batch) => batch.insertAll(mealEntries, rows));
  }

  Future<void> deleteMealEntry(String id) =>
      (delete(mealEntries)..where((e) => e.id.equals(id))).go();

  Future<void> deleteMealEntries(Iterable<String> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    await (delete(mealEntries)..where((e) => e.id.isIn(list))).go();
  }

  Future<void> updateMealEntry(String id, MealEntriesCompanion patch) =>
      (update(mealEntries)..where((e) => e.id.equals(id))).write(
        patch.copyWith(updatedAt: Value(_clock())),
      );

  // ---------- weight ----------

  Stream<List<WeightLog>> watchWeightLogs() => (select(
    weightLogs,
  )..orderBy([(w) => OrderingTerm.asc(w.loggedAt)])).watch();

  Future<List<WeightLog>> getWeightLogs() => (select(
    weightLogs,
  )..orderBy([(w) => OrderingTerm.asc(w.loggedAt)])).get();

  Future<List<WeightLog>> getWeightLogsBetween(DateTime start, DateTime end) =>
      (select(weightLogs)
            ..where(
              (w) =>
                  w.loggedAt.isBiggerOrEqualValue(start) &
                  w.loggedAt.isSmallerThanValue(end),
            )
            ..orderBy([(w) => OrderingTerm.asc(w.loggedAt)]))
          .get();

  Future<void> addWeightLog(WeightLogsCompanion log) =>
      into(weightLogs).insert(log);

  Future<void> deleteWeightLog(String id) =>
      (delete(weightLogs)..where((w) => w.id.equals(id))).go();

  // ---------- milestones ----------

  Stream<List<GoalMilestone>> watchGoalMilestones() =>
      (select(goalMilestones)..orderBy([
            (m) => OrderingTerm.asc(m.createdAt),
            (m) => OrderingTerm.asc(m.percent),
          ]))
          .watch();

  Future<List<GoalMilestone>> getGoalMilestones() =>
      (select(goalMilestones)..orderBy([
            (m) => OrderingTerm.asc(m.createdAt),
            (m) => OrderingTerm.asc(m.percent),
          ]))
          .get();

  Future<void> upsertGoalMilestones(
    Iterable<GoalMilestonesCompanion> rows,
  ) async {
    final list = rows.toList();
    if (list.isEmpty) return;
    await batch(
      (batch) => batch.insertAllOnConflictUpdate(goalMilestones, list),
    );
  }

  Future<void> deleteGoalMilestonesOfKind(String kind) =>
      (delete(goalMilestones)..where((m) => m.kind.equals(kind))).go();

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

  Future<void> setSetting(String key, String value) => into(appSettings)
      .insertOnConflictUpdate(
        AppSettingsCompanion.insert(
          key: key,
          value: value,
          updatedAt: Value(_clock()),
        ),
      );

  /// Writes several settings atomically so stream listeners only see one new
  /// snapshot (used by reminder toggles and time pickers).
  Future<void> setSettings(Map<String, String> values) async {
    if (values.isEmpty) return;
    final updatedAt = _clock();
    await batch((batch) {
      batch.insertAllOnConflictUpdate(appSettings, [
        for (final entry in values.entries)
          AppSettingsCompanion.insert(
            key: entry.key,
            value: entry.value,
            updatedAt: Value(updatedAt),
          ),
      ]);
    });
  }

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
        FastingSessionsCompanion(endAt: Value(_clock())),
      );

  // ---------- maintenance ----------

  Future<void> clearAllData() => transaction(_deleteAllRows);

  Future<void> _deleteAllRows() async {
    await delete(mealEntries).go();
    await delete(weightLogs).go();
    await delete(healthSamples).go();
    await delete(fastingSessions).go();
    await delete(goalMilestones).go();
    await delete(weightPlans).go();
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
    List<GoalMilestone> milestoneRows = const [],
    List<WeightPlan> planRows = const [],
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
        batch.insertAll(goalMilestones, milestoneRows);
        batch.insertAll(weightPlans, planRows);
      });
    });
  }
}
