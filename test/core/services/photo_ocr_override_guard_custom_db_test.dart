import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/food_library_service.dart';
import 'package:qingka/core/services/food_name_matcher.dart';
import 'package:qingka/core/services/photo_ocr_service.dart';

/// Custom-library guards that complement
/// `photo_ocr_override_guard_test.dart`: raw-only libraries must never satisfy
/// composite dish queries, and the cloud non-strict path rejects wildly
/// implausible energy / macro replacements.
void main() {
  const sandwich1Name = '胜记和塔里塔里鸡扒三明治';
  const cloudSandwich1 = AiFoodItem(
    name: sandwich1Name,
    grams: 150,
    calories: 443,
    proteinG: 22,
    fatG: 20,
    carbsG: 42,
    sodiumMg: 900,
    confidence: 0.82,
    unit: '盒',
    quantity: 1,
    assumptions: ['图片为商品页截图，按标注每份约443千卡估算'],
  );

  test(
    'a library with only raw ingredients never matches composite queries',
    () async {
      final rawDb = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(rawDb.close);
      Future<void> insertRaw(
        String id,
        String name,
        String category,
        String source,
        double calories,
      ) {
        return rawDb.addCustomFood(
          FoodsCompanion.insert(
            id: id,
            name: name,
            category: category,
            caloriesPer100g: calories,
            proteinPer100g: 10,
            fatPer100g: 2,
            carbsPer100g: 2,
            sodiumPer100g: 20,
            defaultPortionGrams: const Value(100),
            portionLabel: const Value('100g'),
            source: Value(source),
          ),
        );
      }

      await insertRaw('lettuce', '生菜', '蔬菜', 'curated', 12);
      await insertRaw('tuna', '金枪鱼', '水产', 'cnf', 99);
      await insertRaw('chicken', '鸡胸肉', '肉蛋', 'cnf', 118);
      await insertRaw('beef', '牛肉', '肉蛋', 'cnf', 160);
      await insertRaw('tomato', '番茄', '蔬菜', 'curated', 15);

      for (final query in const ['番茄炒蛋', '牛肉汉堡', '鸡扒三明治', '金枪鱼三明治', '鸡胸肉三明治']) {
        expect(
          await FoodNameMatcher.matchLibrary(rawDb, query),
          isNull,
          reason: query,
        );
        final topK = await FoodNameMatcher.matchTopK(rawDb, query);
        final names = topK.map((c) => c.food.name).toSet();
        expect(
          names.intersection({'生菜', '金枪鱼', '鸡胸肉', '牛肉', '番茄'}),
          isEmpty,
          reason: query,
        );
      }

      final ocr = PhotoOcrService();
      expect(
        await ocr.extractOcrFoodCandidates(rawDb, '生菜 金枪鱼 鸡蛋 鸡胸肉 牛肉 番茄'),
        isEmpty,
      );
    },
  );

  test(
    'branded chain candidate with wildly different energy/carbs is rejected',
    () async {
      final guardDb = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(guardDb.close);
      Future<void> insertChain(
        String id,
        String name, {
        required double calories,
        required double protein,
        required double fat,
        required double carbs,
      }) {
        return guardDb.addCustomFood(
          FoodsCompanion.insert(
            id: id,
            name: name,
            category: '主食',
            caloriesPer100g: calories,
            proteinPer100g: protein,
            fatPer100g: fat,
            carbsPer100g: carbs,
            sodiumPer100g: 300,
            defaultPortionGrams: const Value(120),
            portionLabel: const Value('1个'),
            source: const Value('chain'),
          ),
        );
      }

      // Same sandwich category and branded chain row, but very low energy.
      await insertChain(
        'light-sandwich',
        '轻爽三明治',
        calories: 30,
        protein: 2,
        fat: 0.5,
        carbs: 4,
      );
      // Plausible energy but zero carbs (the 40 g carb -> 0 g carb failure).
      await insertChain(
        'pure-meat-sandwich',
        '纯肉三明治',
        calories: 230,
        protein: 20,
        fat: 10,
        carbs: 0,
      );
      final guardLibrary = FoodLibraryService(guardDb, AiService());

      final light = await guardLibrary.resolveRecognizedItems(const [
        cloudSandwich1,
      ], ocrText: '轻爽三明治');
      expect(light.single.name, sandwich1Name);
      expect(light.single.calories, closeTo(443, 0.01));
      expect(light.single.fromLibrary, isFalse);

      final zeroCarb = await guardLibrary.resolveRecognizedItems(const [
        cloudSandwich1,
      ], ocrText: '纯肉三明治');
      expect(zeroCarb.single.name, sandwich1Name);
      expect(zeroCarb.single.calories, closeTo(443, 0.01));
      expect(zeroCarb.single.carbsG, closeTo(42, 0.01));
      expect(zeroCarb.single.fromLibrary, isFalse);
    },
  );

  test(
    'weak partial OCR substring does not override a specific cloud dish',
    () async {
      final guardDb = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(guardDb.close);
      // Branded chain sandwich row, but OCR only read the unbranded tail of a
      // different product title.
      await guardDb.addCustomFood(
        FoodsCompanion.insert(
          id: 'hm-sandwich',
          name: '盒马全麦奥尔良鲜蔬三明治',
          category: '主食',
          caloriesPer100g: 191.1,
          proteinPer100g: 12.2,
          fatPer100g: 4.4,
          carbsPer100g: 24.4,
          sodiumPer100g: 400,
          defaultPortionGrams: const Value(150),
          portionLabel: const Value('1个'),
          source: const Value('chain'),
        ),
      );
      final guardLibrary = FoodLibraryService(guardDb, AiService());
      final resolved = await guardLibrary.resolveRecognizedItems(const [
        cloudSandwich1,
      ], ocrText: '全麦奥尔良鲜蔬三明治');
      expect(resolved.single.name, sandwich1Name);
      expect(resolved.single.calories, closeTo(443, 0.01));
      expect(resolved.single.fromLibrary, isFalse);
    },
  );
}
