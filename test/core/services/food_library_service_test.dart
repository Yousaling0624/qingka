import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/food_units.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/food_library_service.dart';

import '../../support/fixtures.dart';

const _config = AiConfig(
  baseUrl: 'https://example.com/v1',
  model: 'test-model',
  apiKey: 'sk-test',
  enabled: true,
);

class _FakeAiService extends AiService {
  _FakeAiService(this.profile);

  final FoodEstimate profile;
  final List<String> names = [];

  @override
  Future<FoodEstimate> estimateDishProfile({
    required String name,
    required AiConfig config,
  }) async {
    names.add(name);
    return profile;
  }
}

void main() {
  group('FoodLibraryService.itemFromFood', () {
    test('scales per-100g nutrition to the requested portion', () {
      final food = makeFood();

      final item = FoodLibraryService.itemFromFood(food, 150);

      expect(item.name, '米饭');
      expect(item.grams, 150);
      expect(item.calories, closeTo(food.caloriesPer100g * 1.5, 0.001));
      expect(item.proteinG, closeTo(food.proteinPer100g * 1.5, 0.001));
      expect(item.fatG, closeTo(food.fatPer100g * 1.5, 0.001));
      expect(item.carbsG, closeTo(food.carbsPer100g * 1.5, 0.001));
      expect(item.sodiumMg, closeTo(food.sodiumPer100g * 1.5, 0.001));
      expect(item.category, food.category);
      expect(item.confidence, 1);
      expect(item.assumptions, contains('来自本地食物库'));
    });

    test('zero grams produce zero nutrition without dividing by zero', () {
      final item = FoodLibraryService.itemFromFood(makeFood(), 0);

      expect(item.grams, 0);
      expect(item.calories, 0);
      expect(item.proteinG, 0);
    });
  });

  group('FoodLibraryService.suggestByName', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() => db.close());

    Future<void> insertBun() => db.addCustomFood(
      FoodsCompanion.insert(
        id: 'bun',
        name: '小笼汤包',
        category: '主食',
        caloriesPer100g: 220,
        proteinPer100g: 12,
        fatPer100g: 10,
        carbsPer100g: 20,
        sodiumPer100g: 480,
        defaultPortionGrams: const Value(25),
        portionLabel: const Value('1个'),
        unitsJson: const Value(
          '[{"label":"个","grams":25},{"label":"笼","grams":200}]',
        ),
        source: const Value('curated'),
      ),
    );

    test('fills serving and units from a local library row', () async {
      await insertBun();
      final ai = _FakeAiService(
        const FoodEstimate(
          name: '不应调用',
          grams: 100,
          calories: 100,
          proteinG: 1,
          fatG: 1,
          carbsG: 1,
          sodiumMg: 1,
        ),
      );
      final suggestion = await FoodLibraryService(
        db,
        ai,
      ).suggestByName(name: '小笼汤包', config: _config);

      expect(suggestion, isNotNull);
      expect(suggestion!.fromLibrary, isTrue);
      expect(suggestion.defaultPortionGrams, 25);
      expect(suggestion.portionLabel, '1个');
      expect(suggestion.units, const [
        FoodUnit(label: '个', grams: 25),
        FoodUnit(label: '笼', grams: 200),
      ]);
      expect(suggestion.caloriesPer100g, 220);
      expect(ai.names, isEmpty);
    });

    test(
      'asks AI for a typical serving when the library has no match',
      () async {
        final ai = _FakeAiService(
          const FoodEstimate(
            name: '小笼汤包',
            grams: 25,
            calories: 55,
            proteinG: 3,
            fatG: 2.5,
            carbsG: 5,
            sodiumMg: 120,
            category: '主食',
            portionLabel: '1个',
            units: [FoodUnit(label: '个', grams: 25)],
          ),
        );
        final suggestion = await FoodLibraryService(
          db,
          ai,
        ).suggestByName(name: '小笼汤包', config: _config);

        expect(ai.names, ['小笼汤包']);
        expect(suggestion, isNotNull);
        expect(suggestion!.fromLibrary, isFalse);
        expect(suggestion.category, '主食');
        expect(suggestion.defaultPortionGrams, 25);
        expect(suggestion.portionLabel, '1个');
        expect(suggestion.units, const [FoodUnit(label: '个', grams: 25)]);
        expect(suggestion.caloriesPer100g, closeTo(220, 0.001));
        expect(suggestion.proteinPer100g, closeTo(12, 0.001));
      },
    );

    test('returns null when neither library nor AI can answer', () async {
      final ai = _FakeAiService(
        const FoodEstimate(
          name: 'x',
          grams: 100,
          calories: 100,
          proteinG: 1,
          fatG: 1,
          carbsG: 1,
          sodiumMg: 1,
        ),
      );
      const noKey = AiConfig(
        baseUrl: 'https://example.com/v1',
        model: 'test-model',
        apiKey: '',
        enabled: true,
      );
      final service = FoodLibraryService(db, ai);
      expect(await service.suggestByName(name: '不存在', config: noKey), isNull);
      expect(await service.suggestByName(name: ' ', config: _config), isNull);
      expect(ai.names, isEmpty);
    });
  });

  group('FoodLibraryService.ensureFood', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() => db.close());

    test('stores household units and one-unit default portion', () async {
      final service = FoodLibraryService(db, AiService());
      await service.ensureFood(
        const AiFoodItem(
          name: '猪肉玉米包',
          grams: 120,
          quantity: 2,
          unit: '个',
          calories: 260,
          proteinG: 10,
          fatG: 8,
          carbsG: 36,
          sodiumMg: 400,
          category: '主食',
        ),
      );

      final food = await db.findFoodByName('猪肉玉米包');
      expect(food, isNotNull);
      expect(food!.source, 'ai');
      expect(food.defaultPortionGrams, closeTo(60, 0.001));
      expect(food.portionLabel, '1个');
      expect(food.unitsJson, '[{"label":"个","grams":60.0}]');
    });
  });
}
