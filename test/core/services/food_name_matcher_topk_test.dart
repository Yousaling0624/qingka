import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/recognition_progress.dart';
import 'package:qingka/core/repositories/meal_log_repository.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/describe_log_service.dart';
import 'package:qingka/core/services/food_library_service.dart';
import 'package:qingka/core/services/food_name_matcher.dart';

class _StubDescribeAi extends AiService {
  _StubDescribeAi(this.result);

  final AiDescribeResult result;

  @override
  Future<AiDescribeResult> describeMeal({
    required String message,
    required List<AiFoodItem> draft,
    required AiConfig config,
    void Function(RecognitionProgress)? onProgress,
  }) async => result;
}

Future<void> _insert(
  AppDatabase db, {
  required String id,
  required String name,
  String source = 'chain',
  bool isCustom = false,
  double calories = 200,
  double protein = 10,
  double fat = 8,
  double carbs = 22,
  double portionGrams = 100,
  String portionLabel = '1份',
}) {
  return db.addCustomFood(
    FoodsCompanion.insert(
      id: id,
      name: name,
      category: '菜品',
      caloriesPer100g: calories,
      proteinPer100g: protein,
      fatPer100g: fat,
      carbsPer100g: carbs,
      sodiumPer100g: 200,
      defaultPortionGrams: Value(portionGrams),
      portionLabel: Value(portionLabel),
      source: Value(source),
      isCustom: Value(isCustom),
    ),
  );
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() => db.close());

  group('FoodNameMatcher.matchTopK', () {
    test(
      'returns ordered Top-K with exact / loose ahead and respects limit',
      () async {
        await _insert(db, id: 'w1', name: '汉堡王大皇堡', calories: 220);
        await _insert(db, id: 'w2', name: '汉堡王大皇堡（天椒）', calories: 238);
        await _insert(db, id: 'w3', name: '麦当劳巨无霸', calories: 233);

        final list = await FoodNameMatcher.matchTopK(db, '汉堡王大皇堡', limit: 2);
        expect(list, hasLength(2));
        expect(list.first.kind, 'exact');
        expect(list.first.food.id, 'w1');
        expect(list.first.score, greaterThan(list.last.score));
      },
    );

    test('includes user custom foods but excludes legacy ai rows', () async {
      await _insert(
        db,
        id: 'c1',
        name: '妈妈的秘制卤肉饭',
        source: 'custom',
        isCustom: true,
        calories: 185,
      );
      await _insert(
        db,
        id: 'ai1',
        name: '秘制卤肉饭',
        source: 'ai',
        isCustom: false,
      );

      final list = await FoodNameMatcher.matchTopK(db, '秘制卤肉饭');
      expect(list, isNotEmpty);
      expect(list.any((c) => c.food.id == 'c1'), isTrue);
      expect(list.any((c) => c.food.id == 'ai1'), isFalse);

      final noCustom = await FoodNameMatcher.matchTopK(
        db,
        '秘制卤肉饭',
        includeCustom: false,
      );
      expect(noCustom.any((c) => c.food.id == 'c1'), isFalse);
    });

    test('brand and spec conflicts stay excluded from Top-K', () async {
      await _insert(db, id: 'm1', name: '麦当劳巨无霸', source: 'chain');
      await _insert(db, id: 'k1', name: '肯德基巨无霸双层堡', source: 'chain');

      final list = await FoodNameMatcher.matchTopK(db, '汉堡王大皇堡');
      expect(list.where((c) => c.food.id == 'm1'), isEmpty);
      expect(list.where((c) => c.food.id == 'k1'), isEmpty);

      final cups = await FoodNameMatcher.matchTopK(db, '大杯生椰拿铁');
      // No 瑞幸 medium/small cups inserted -> no hard spec conflicts.
      expect(cups, isEmpty);
    });

    test(
      'decomposes rice bowl combos into decomposed fallback chips',
      () async {
        await _insert(db, id: 'hmj', name: '黄焖鸡', source: 'cnf', calories: 160);
        await _insert(db, id: 'rice', name: '米饭', source: 'cnf', calories: 116);

        final list = await FoodNameMatcher.matchTopK(db, '黄焖鸡盖饭');
        // Strips 盖饭 suffix and finds 黄焖鸡 as decomposed suggestion.
        expect(list, isNotEmpty);
        expect(list.first.kind, 'score');
        expect(list.any((c) => c.food.id == 'hmj'), isTrue);

        // When only a generic combo keyword hits, decomposition surfaces the
        // core dish as `decomposed` (never auto-bound).
        await _insert(db, id: 'jf', name: '鸡排', source: 'cnf');
        final decomposedOnly = await FoodNameMatcher.matchTopK(db, '鸡排盖饭');
        expect(decomposedOnly, isNotEmpty);
        expect(decomposedOnly.first.food.id, 'jf');
        expect(decomposedOnly.first.kind, 'decomposed');
        expect(FoodNameMatcher.highConfidenceFood(decomposedOnly), isNull);
        final pureFallback = await FoodNameMatcher.matchTopK(db, '黄焖鸡米饭');
        expect(pureFallback, isNotEmpty);
        final decompHits = pureFallback.where((c) => c.kind == 'decomposed');
        for (final d in decompHits) {
          expect(d.score, lessThan(80));
        }
      },
    );

    test('isHighConfidenceMatch rejects conflicting close ties', () {
      final c1 = FoodMatchCandidate(
        food: _food('1', '香辣鸡腿堡', 'estimate'),
        score: 92,
        kind: 'score',
      );
      final c2 = FoodMatchCandidate(
        food: _food('2', '奥尔良烤鸡腿堡', 'estimate'),
        score: 90,
        kind: 'score',
      );
      expect(FoodNameMatcher.isHighConfidenceMatch([c1, c2]), isFalse);
      expect(FoodNameMatcher.highConfidenceFood([c1]), isNotNull);
    });
  });

  group('Strict matching policy (local default + config override)', () {
    test(
      'AiConfig effectiveStrictLibraryMatch defaults local=true cloud=false',
      () {
        const local = AiConfig(
          baseUrl: '',
          model: '',
          apiKey: '',
          enabled: true,
          engine: AiEngine.local,
        );
        const cloud = AiConfig(
          baseUrl: 'https://api.deepseek.com/v1',
          model: 'deepseek-chat',
          apiKey: 'k',
          enabled: true,
        );
        expect(local.effectiveStrictLibraryMatch, isTrue);
        expect(cloud.effectiveStrictLibraryMatch, isFalse);
        expect(
          cloud
              .copyWith(strictFoodLibraryMatch: true)
              .effectiveStrictLibraryMatch,
          isTrue,
        );
        expect(
          local
              .copyWith(strictFoodLibraryMatch: false)
              .effectiveStrictLibraryMatch,
          isFalse,
        );
      },
    );

    test('FoodLibraryService.resolveStrictItems auto-binds high confidence and leaves misses unconfirmed', () async {
      await _insert(db, id: 'rice', name: '米饭', source: 'cnf', calories: 116);
      await _insert(db, id: 'hmj', name: '黄焖鸡', source: 'cnf', calories: 160);
      final lib = FoodLibraryService(db, AiService());
      final resolved = await lib.resolveStrictItems([
        const AiFoodItem(
          name: '米饭',
          grams: 150,
          calories: 999,
          proteinG: 1,
          fatG: 1,
          carbsG: 1,
          sodiumMg: 1,
        ),
        const AiFoodItem(
          name: '神秘水果捞杯装特调',
          grams: 250,
          calories: 320,
          proteinG: 5,
          fatG: 8,
          carbsG: 50,
          sodiumMg: 20,
        ),
      ]);
      expect(resolved[0].matched, isTrue);
      expect(resolved[0].item.name, '米饭');
      expect(resolved[0].item.foodId, 'rice');
      expect(resolved[0].item.fromLibrary, isTrue);
      expect(resolved[0].item.calories, closeTo(174, 0.1));

      expect(resolved[1].matched, isFalse);
      expect(resolved[1].item.fromLibrary, isFalse);
      expect(resolved[1].item.logOnly, isFalse);
    });

    test(
      'DescribeLogService strict mode does not auto-create ai foods in DB',
      () async {
        await _insert(db, id: 'rice', name: '米饭', source: 'cnf', calories: 116);
        final ai = _StubDescribeAi(
          const AiDescribeResult(
            local: true,
            items: [
              AiFoodItem(
                name: '米饭',
                grams: 200,
                calories: 200,
                proteinG: 5,
                fatG: 1,
                carbsG: 44,
                sodiumMg: 2,
              ),
              AiFoodItem(
                name: '外婆私房凉拌鸡丝魔芋面',
                grams: 300,
                calories: 420,
                proteinG: 25,
                fatG: 12,
                carbsG: 50,
                sodiumMg: 900,
              ),
            ],
          ),
        );
        final service = DescribeLogService(db, ai);
        const config = AiConfig(
          baseUrl: '',
          model: '',
          apiKey: '',
          enabled: true,
          engine: AiEngine.local,
        );
        final result = await service.parse(
          message: '中午吃了米饭和魔芋面',
          draft: const [],
          config: config,
        );
        expect(result.items, hasLength(2));
        expect(result.items.first.fromLibrary, isTrue);
        expect(result.items.last.fromLibrary, isFalse);
        expect(await db.findFoodByName('外婆私房凉拌鸡丝魔芋面'), isNull);
        expect(
          (await db.getAllFoods()).where((f) => f.source == 'ai'),
          isEmpty,
        );
      },
    );

    test('MealLogRepository never creates ai foods for logOnly or foodId-bound items', () async {
      await _insert(db, id: 'rice', name: '米饭', source: 'cnf', calories: 116);
      final library = FoodLibraryService(db, AiService());
      final repo = MealLogRepository(db, () => DateTime(2026, 1, 1, 12));
      await repo.recordPhotoItems(
        items: const [
          AiFoodItem(
            name: '米饭',
            grams: 150,
            calories: 174,
            proteinG: 4,
            fatG: 0.5,
            carbsG: 39,
            sodiumMg: 3,
            fromLibrary: true,
            foodId: 'rice',
          ),
          AiFoodItem(
            name: '未入库特色菜',
            grams: 200,
            calories: 280,
            proteinG: 12,
            fatG: 9,
            carbsG: 30,
            sodiumMg: 400,
            logOnly: true,
          ),
        ],
        eatenAt: DateTime(2026, 1, 1, 12),
        mealType: 'lunch',
        mock: false,
        library: library,
      );
      final entries = await db.select(db.mealEntries).get();
      expect(entries, hasLength(2));
      expect(entries[0].foodId, 'rice');
      expect(entries[1].foodId, isNull);
      expect(await db.findFoodByName('未入库特色菜'), isNull);
    });
  });
}

Food _food(String id, String name, String source) => Food(
  id: id,
  name: name,
  pinyin: '',
  category: '主食',
  caloriesPer100g: 200,
  proteinPer100g: 10,
  fatPer100g: 5,
  carbsPer100g: 30,
  sodiumPer100g: 100,
  defaultPortionGrams: 100,
  portionLabel: '100g',
  unitsJson: '[]',
  source: source,
  isCustom: false,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);
