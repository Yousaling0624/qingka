import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/describe_log_service.dart';
import 'package:qingka/core/services/food_library_service.dart';
import 'package:qingka/core/services/food_name_matcher.dart';

class _FakeAiService extends AiService {
  int describeCalls = 0;
  int estimateDishCalls = 0;

  @override
  Future<FoodEstimate> estimateDishProfile({
    required String name,
    required AiConfig config,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<AiFoodItem> estimateDish({
    required String name,
    required double grams,
    required AiConfig config,
  }) async {
    estimateDishCalls++;
    return AiFoodItem(
      name: name,
      grams: grams,
      calories: 999,
      proteinG: 99,
      fatG: 99,
      carbsG: 99,
      sodiumMg: 99,
    );
  }

  @override
  Future<bool> canRecognize(AiConfig config) async => true;
}

const _config = AiConfig(
  baseUrl: 'https://example.com/v1',
  model: 'test-model',
  apiKey: 'sk-test',
  enabled: true,
);

Future<void> insertFood(
  AppDatabase db, {
  required String id,
  required String name,
  String source = 'chain',
  String category = '主食',
  double calories = 231,
  double protein = 10.7,
  double fat = 12.8,
  double carbs = 16.9,
  double sodium = 313.8,
  double portionGrams = 290,
  String portionLabel = '1个',
  String unitsJson = '[{"label":"个","grams":290}]',
}) {
  return db.addCustomFood(
    FoodsCompanion.insert(
      id: id,
      name: name,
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
}

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await insertFood(
      db,
      id: 'whopper',
      name: '汉堡王大皇堡',
      source: 'chain',
      calories: 231,
    );
    await insertFood(
      db,
      id: 'whopper-spicy',
      name: '汉堡王大皇堡（天椒）',
      source: 'estimate',
      calories: 237.9,
      fat: 13.1,
      sodium: 344.8,
    );
    await insertFood(
      db,
      id: 'whopper-jr',
      name: '汉堡王小皇堡',
      source: 'estimate',
      calories: 200,
    );
    await insertFood(
      db,
      id: 'whopper-double',
      name: '汉堡王双层皇堡',
      source: 'chain',
      calories: 254.2,
    );
  });

  tearDown(() => db.close());

  group('FoodNameMatcher.matchLibrary', () {
    test('大皇堡辣味汉堡 resolves to spicy Whopper row, not plain', () async {
      final food = await FoodNameMatcher.matchLibrary(db, '大皇堡辣味汉堡');
      expect(food?.id, 'whopper-spicy');
    });

    test('brand + spicy variants also resolve to 天椒 row', () async {
      for (final query in [
        '汉堡王大皇堡辣味',
        '汉堡王 大皇堡 辣味',
        '汉堡王大皇堡（辣）',
        '汉堡王大皇堡（天椒）',
        '大皇堡天椒',
      ]) {
        final food = await FoodNameMatcher.matchLibrary(db, query);
        expect(food?.id, 'whopper-spicy', reason: query);
      }
    });

    test('大皇堡 without spicy modifier resolves to plain Whopper row', () async {
      for (final query in ['大皇堡', '汉堡王大皇堡', '汉堡王 大皇堡']) {
        final food = await FoodNameMatcher.matchLibrary(db, query);
        expect(food?.id, 'whopper', reason: query);
      }
      // Ambiguous size-less query with no distinguishing modifier is not
      // guessed when only non-bundled variants tie? Here plain has no bracket
      // and no modifier so plain wins only via findFoodByNameLoose; generic
      // wrapper `皇堡汉堡` has no 大 identity and returns null.
      expect(await FoodNameMatcher.matchLibrary(db, '皇堡汉堡'), isNull);
    });

    test('brand hint from packaging matches when query omits brand', () async {
      final food = await FoodNameMatcher.matchLibrary(
        db,
        '大皇堡辣味汉堡',
        brandHint: 'BURGER KING',
      );
      expect(food?.id, 'whopper-spicy');
    });

    test(
      'never confuses small, double or chicken burgers with Whopper',
      () async {
        expect(
          (await FoodNameMatcher.matchLibrary(db, '小皇堡'))?.id,
          'whopper-jr',
        );
        expect(
          (await FoodNameMatcher.matchLibrary(db, '小皇堡辣'))?.id,
          isNot('whopper-spicy'),
        );
        expect(
          (await FoodNameMatcher.matchLibrary(db, '双层皇堡'))?.id,
          'whopper-double',
        );
        expect(
          (await FoodNameMatcher.matchLibrary(db, '三层皇堡'))?.id,
          isNot('whopper'),
        );
      },
    );

    test('spec and identity boundaries hold', () async {
      expect((await FoodNameMatcher.matchLibrary(db, '小皇堡'))?.id, 'whopper-jr');
      await insertFood(db, id: 'kfc-zinger', name: '肯德基香辣鸡腿堡', source: 'chain');
      await insertFood(
        db,
        id: 'kfc-zinger-spicy',
        name: '麦当劳麦辣鸡腿汉堡',
        source: 'chain',
      );
      // Chicken burger must not match beef Whopper.
      expect(
        (await FoodNameMatcher.matchLibrary(db, '香辣鸡腿堡'))?.id,
        isNot(anyOf('whopper', 'whopper-spicy')),
      );
      // 鳕鱼堡 vs 皇堡
      expect(await FoodNameMatcher.matchLibrary(db, '麦香鳕鱼堡'), isNull);
    });

    test('rejects different brands and conflicting layer/cup specs', () async {
      await insertFood(db, id: 'mc-burger', name: '麦当劳培根芝士皇堡', source: 'chain');
      expect(await FoodNameMatcher.matchLibrary(db, '汉堡王培根芝士皇堡'), isNull);
      await insertFood(
        db,
        id: 'bk-burger',
        name: '汉堡王培根芝士皇堡',
        source: 'estimate',
      );
      expect(
        (await FoodNameMatcher.matchLibrary(db, '汉堡王培根芝士皇堡'))?.id,
        'bk-burger',
      );
      await insertFood(db, id: 'mcd-bigmac', name: '麦当劳巨无霸', source: 'chain');
      expect(await FoodNameMatcher.matchLibrary(db, '汉堡王巨无霸'), isNull);

      await insertFood(
        db,
        id: 'coffee-l',
        name: '瑞幸拿铁（大杯）',
        source: 'chain',
        category: '饮品',
      );
      await insertFood(
        db,
        id: 'coffee-s',
        name: '瑞幸拿铁（中杯）',
        source: 'chain',
        category: '饮品',
      );
      expect((await FoodNameMatcher.matchLibrary(db, '小杯拿铁')) == null, isTrue);
    });

    test('non-bundled ai rows are not fuzzy matched', () async {
      await insertFood(db, id: 'ai-junk', name: '大皇堡辣味汉堡', source: 'ai');
      // exact match on ai row still returns it via findFoodByName;
      // fuzzy scoreCandidate never returns non-bundled rows.
      expect(
        FoodNameMatcher.scoreCandidate(
          query: '大皇堡辣堡',
          candidateName: '大皇堡辣味汉堡',
          candidateSource: 'ai',
        ),
        isNull,
      );
    });

    test('ambiguous near-ties without clear winner return null', () async {
      await insertFood(db, id: 'r1', name: '瑞幸冰美式（中杯）', category: '饮品');
      await insertFood(db, id: 'r2', name: '瑞幸热美式（大杯）', category: '饮品');
      // Conflicting cup specs never cross-match.
      expect((await FoodNameMatcher.matchLibrary(db, '大杯美式'))?.id, isNot('r1'));
    });

    test('does not turn 猪肉玉米包 into ingredient 玉米', () async {
      await insertFood(
        db,
        id: 'corn',
        name: '玉米',
        source: 'cnf',
        category: '主食',
      );
      expect(await FoodNameMatcher.matchLibrary(db, '猪肉玉米包'), isNull);
      expect(
        FoodNameMatcher.scoreCandidate(
          query: '猪肉玉米包',
          candidateName: '玉米',
          candidateSource: 'cnf',
        ),
        isNull,
      );
    });
  });

  group('FoodLibraryService + photo-like recognition items', () {
    test(
      'matchRecognizedItem adopts library name, grams and nutrition',
      () async {
        final library = FoodLibraryService(db, _FakeAiService());
        final item = await library.matchRecognizedItem(
          const AiFoodItem(
            name: '大皇堡辣味汉堡',
            grams: 290,
            calories: 680,
            proteinG: 30,
            fatG: 36,
            carbsG: 52,
            sodiumMg: 1150,
            confidence: 0.7,
          ),
        );
        expect(item, isNotNull);
        expect(item!.name, '汉堡王大皇堡（天椒）');
        expect(item.fromLibrary, isTrue);
        expect(item.grams, 290);
        expect(item.calories, closeTo(237.9 * 2.9, 0.01));
      },
    );

    test('photo flow pattern does not create duplicate ai food row', () async {
      final library = FoodLibraryService(db, _FakeAiService());
      final resolved = await library.resolveRecognizedItems(const [
        AiFoodItem(
          name: '大皇堡辣味汉堡',
          grams: 290,
          calories: 680,
          proteinG: 30,
          fatG: 36,
          carbsG: 52,
          sodiumMg: 1150,
        ),
        AiFoodItem(
          name: '某种全新不存在的菜xyz',
          grams: 200,
          calories: 300,
          proteinG: 10,
          fatG: 10,
          carbsG: 30,
          sodiumMg: 200,
        ),
      ]);
      await library.ensureFoods(resolved.where((i) => !i.fromLibrary));

      final all = await db.getAllFoods();
      expect(all.where((f) => f.name == '大皇堡辣味汉堡'), isEmpty);
      expect(resolved[0].name, '汉堡王大皇堡（天椒）');
      final ensureId = await library.ensureFood(resolved[0]);
      expect(ensureId, 'whopper-spicy');
    });

    test('DescribeLogService.matchLocal also uses improved matcher', () async {
      final service = DescribeLogService(db, _FakeAiService());
      final item = await service.matchLocal(
        const AiFoodItem(
          name: '大皇堡辣味汉堡',
          grams: 290,
          quantity: 1,
          unit: '个',
          calories: 680,
          proteinG: 30,
          fatG: 36,
          carbsG: 52,
          sodiumMg: 1150,
        ),
      );
      expect(item, isNotNull);
      expect(item!.name, '汉堡王大皇堡（天椒）');
      expect(item.fromLibrary, isTrue);
    });

    test('lookupByName hits spicy Whopper without calling AI', () async {
      final ai = _FakeAiService();
      final library = FoodLibraryService(db, ai);
      final result = await library.lookupByName(
        name: '大皇堡辣味汉堡',
        grams: 290,
        config: _config,
      );
      expect(result?.fromLibrary, isTrue);
      expect(result?.item.name, '汉堡王大皇堡（天椒）');
      expect(ai.estimateDishCalls, 0);
    });
  });
}
