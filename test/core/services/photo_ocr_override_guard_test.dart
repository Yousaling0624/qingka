import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/food_library_service.dart';
import 'package:qingka/core/services/food_name_matcher.dart';
import 'package:qingka/core/services/photo_ocr_service.dart';

/// Regression tests for the two real-device cloud photo-recognition failures:
///
/// 1. A product-page screenshot of `胜记和塔里塔里鸡扒三明治` (443 kcal) was
///    rewritten to raw `生菜` (18 kcal) because OCR picked `生菜` out of the
///    page text and `resolveRecognizedItems` blindly bound the first OCR row.
/// 2. An order screenshot of `【蛋+金枪鱼】小象烘焙谷物迷你汉堡双拼三明治`
///    was rewritten to raw `金枪鱼` (118.8 kcal) for the same reason.
///
/// These tests load the real bundled seed library so they cover the actual
/// rows (`生菜`, `金枪鱼`, `盒马谷物迷你汉堡三明治`, `汉堡王大皇堡（天椒）`…)
/// through OCR cleaning → candidate recall → name matching → resolution.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FoodLibraryService library;

  setUpAll(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.seedIfNeeded();
    library = FoodLibraryService(db, AiService());
  });

  tearDownAll(() => db.close());

  const sandwich1Name = '胜记和塔里塔里鸡扒三明治';
  const sandwich2Name = '【蛋+金枪鱼】小象烘焙谷物迷你汉堡双拼三明治';
  const whopperName = '汉堡王大皇堡（天椒）';

  const ocr1 =
      '每份约443千卡\n'
      '¥6.9/盒\n'
      '胜记和塔里塔里鸡扒三明治150g(3块)\n'
      '2026/12/29生产 3天保质期\n'
      '冷藏 开袋即食 奥尔良风味 多种时蔬\n'
      '生菜';
  const ocr2 =
      '【蛋+金枪鱼】小象烘焙谷物迷你汉堡双拼三明治120g(2枚)\n'
      '规格：120g\n'
      '数量：1';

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
  const cloudSandwich2 = AiFoodItem(
    name: sandwich2Name,
    grams: 120,
    calories: 320,
    proteinG: 14,
    fatG: 12,
    carbsG: 38,
    sodiumMg: 700,
    confidence: 0.8,
    unit: '枚',
    quantity: 2,
    assumptions: ['图片为订单截图，按120g/2枚估算'],
  );

  AiFoodItem localOnly(AiFoodItem item) => item.copyWith(
    local: true,
    calories: 0,
    proteinG: 0,
    fatG: 0,
    carbsG: 0,
    sodiumMg: 0,
    assumptions: const [],
  );

  group('real-device screenshot 1: 鸡扒三明治 must never become 生菜', () {
    test('OCR cleaning drops price/date/shelf-life noise and raw OCR recall is empty', () async {
      final cleaned = PhotoOcrService.cleanOcrText(ocr1);
      expect(cleaned, contains('每份约443千卡'));
      expect(cleaned, contains(sandwich1Name));
      expect(cleaned, isNot(contains('6.9/盒')));
      expect(cleaned, isNot(contains('¥')));
      expect(cleaned, isNot(contains('保质期')));
      expect(cleaned, isNot(contains('开袋即食')));

      final ocr = PhotoOcrService();
      expect(await ocr.extractOcrFoodCandidates(db, cleaned), isEmpty);
      expect(await ocr.extractOcrFoodCandidates(db, ocr1), isEmpty);
      // A bare raw ingredient must not become an OCR candidate either.
      expect(await ocr.extractOcrFoodCandidates(db, '生菜'), isEmpty);
      expect(await ocr.extractOcrFoodCandidates(db, '海底捞生菜'), isEmpty);
    });

    test(
      'cloud non-strict resolution keeps the sandwich and 443 kcal',
      () async {
        expect(await FoodNameMatcher.matchLibrary(db, sandwich1Name), isNull);

        final resolved = await library.resolveRecognizedItems(const [
          cloudSandwich1,
        ], ocrText: ocr1);
        final item = resolved.single;
        expect(item.name, sandwich1Name);
        expect(item.calories, closeTo(443, 0.01));
        expect(item.grams, closeTo(150, 0.01));
        expect(item.proteinG, closeTo(22, 0.01));
        expect(item.carbsG, closeTo(42, 0.01));
        expect(item.fromLibrary, isFalse);
        expect(item.foodId, isNull);
      },
    );

    test(
      'strict resolution (cloud + local model) leaves the sandwich unconfirmed',
      () async {
        final cloud = await library.resolveStrictItems(const [
          cloudSandwich1,
        ], ocrText: ocr1);
        final cloudMatch = cloud.single;
        expect(cloudMatch.matched, isFalse);
        expect(cloudMatch.item.name, sandwich1Name);
        expect(cloudMatch.item.calories, closeTo(443, 0.01));
        final cloudIds = cloudMatch.candidates.map((c) => c.food.name).toList();
        expect(cloudIds, isNot(contains('生菜')));
        expect(cloudIds, isNot(contains('海底捞生菜')));
        expect(cloudIds, isNot(contains('张亮麻辣烫生菜')));

        final local = await library.resolveStrictItems([
          localOnly(cloudSandwich1),
        ], ocrText: ocr1);
        final localMatch = local.single;
        expect(localMatch.matched, isFalse);
        expect(localMatch.item.name, sandwich1Name);
        expect(localMatch.item.calories, 0);
        expect(
          localMatch.candidates.map((c) => c.food.name),
          isNot(contains('生菜')),
        );
      },
    );
  });

  group('real-device screenshot 2: 双拼三明治 must never become 金枪鱼', () {
    test(
      'OCR cleaning drops spec/quantity lines and raw OCR recall is empty',
      () async {
        final cleaned = PhotoOcrService.cleanOcrText(ocr2);
        expect(cleaned, contains('小象烘焙谷物迷你汉堡双拼三明治'));
        expect(cleaned, contains('金枪鱼'));
        expect(cleaned, isNot(contains('规格')));
        expect(cleaned, isNot(contains('数量')));

        final ocr = PhotoOcrService();
        expect(await ocr.extractOcrFoodCandidates(db, cleaned), isEmpty);
        expect(await ocr.extractOcrFoodCandidates(db, ocr2), isEmpty);
        expect(await ocr.extractOcrFoodCandidates(db, '金枪鱼'), isEmpty);
        expect(await ocr.extractOcrFoodCandidates(db, '鸡蛋'), isEmpty);
      },
    );

    test(
      'cloud non-strict resolution keeps the sandwich and ~320 kcal',
      () async {
        expect(await FoodNameMatcher.matchLibrary(db, sandwich2Name), isNull);
        expect(
          await FoodNameMatcher.matchLibrary(db, '小象烘焙谷物迷你汉堡双拼三明治'),
          isNull,
        );
        final topK = await FoodNameMatcher.matchTopK(db, sandwich2Name);
        expect(topK.any((c) => c.food.name == '金枪鱼'), isFalse);

        final resolved = await library.resolveRecognizedItems(const [
          cloudSandwich2,
        ], ocrText: ocr2);
        final item = resolved.single;
        expect(item.name, sandwich2Name);
        expect(item.calories, closeTo(320, 0.01));
        expect(item.grams, closeTo(120, 0.01));
        expect(item.fromLibrary, isFalse);
        expect(item.foodId, isNull);

        // Even OCR text that is just the raw ingredient must not override.
        final rawOcr = await library.resolveRecognizedItems(const [
          cloudSandwich2,
        ], ocrText: '金枪鱼');
        expect(rawOcr.single.name, sandwich2Name);
        expect(rawOcr.single.calories, closeTo(320, 0.01));
      },
    );

    test(
      'strict resolution (cloud + local model) leaves the sandwich unconfirmed',
      () async {
        final cloud = await library.resolveStrictItems(const [
          cloudSandwich2,
        ], ocrText: ocr2);
        final cloudMatch = cloud.single;
        expect(cloudMatch.matched, isFalse);
        expect(cloudMatch.item.name, sandwich2Name);
        expect(cloudMatch.item.calories, closeTo(320, 0.01));
        expect(
          cloudMatch.candidates.map((c) => c.food.name),
          isNot(contains('金枪鱼')),
        );

        final local = await library.resolveStrictItems([
          localOnly(cloudSandwich2),
        ], ocrText: ocr2);
        final localMatch = local.single;
        expect(localMatch.matched, isFalse);
        expect(localMatch.item.name, sandwich2Name);
        expect(
          localMatch.candidates.map((c) => c.food.name),
          isNot(contains('金枪鱼')),
        );
      },
    );
  });

  group('positive regressions: branded OCR still hits', () {
    const whopperOcr = 'WHOPPER\n大皇堡\n3 2 辣\nBURGER KING';
    const whopperText = 'WHOPPER 大皇堡 3 2 辣 BURGER KING';

    test('WHOPPER packaging OCR still recalls 汉堡王大皇堡（天椒）', () async {
      final ocr = PhotoOcrService();
      final candidates = await ocr.extractOcrFoodCandidates(db, whopperOcr);
      expect(candidates, isNotEmpty);
      expect(candidates.first.food.name, whopperName);

      final textCandidates = await ocr.extractOcrFoodCandidates(
        db,
        whopperText,
      );
      expect(textCandidates.first.food.name, whopperName);
    });

    test('大皇堡辣味汉堡 and generic 汉堡 still bind the spicy Whopper', () async {
      final match = await FoodNameMatcher.matchLibrary(db, '大皇堡辣味汉堡');
      expect(match?.name, whopperName);

      final cloud = await library.resolveRecognizedItems(const [
        AiFoodItem(
          name: '大皇堡辣味汉堡',
          grams: 290,
          calories: 680,
          proteinG: 30,
          fatG: 36,
          carbsG: 52,
          sodiumMg: 1150,
        ),
      ], ocrText: whopperText);
      expect(cloud.single.name, whopperName);
      expect(cloud.single.fromLibrary, isTrue);
      expect(cloud.single.calories, closeTo(237.9 * 2.9, 0.1));

      final strict = await library.resolveStrictItems(const [
        AiFoodItem(
          name: '汉堡',
          grams: 300,
          calories: 999,
          proteinG: 99,
          fatG: 99,
          carbsG: 99,
          sodiumMg: 99,
          unit: '个',
          quantity: 1,
        ),
      ], ocrText: whopperText);
      final hit = strict.single;
      expect(hit.matched, isTrue);
      expect(hit.item.name, whopperName);
      expect(hit.item.foodId, isNotNull);
      expect(hit.item.grams, closeTo(290, 0.01));
      expect(hit.item.calories, closeTo(237.9 * 2.9, 0.1));
    });
  });

  group('composite dish vs raw ingredient boundaries', () {
    test(
      'real seed library never aligns composite dishes to single ingredients',
      () async {
        final tomatoEgg = await FoodNameMatcher.matchLibrary(db, '番茄炒蛋');
        expect(tomatoEgg?.name, '番茄炒蛋');
        expect(tomatoEgg?.name, isNot('番茄'));
        expect(
          FoodNameMatcher.scoreCandidate(
            query: '番茄炒蛋',
            candidateName: '番茄',
            candidateSource: 'curated',
            candidateCategory: '蔬菜',
          ),
          isNull,
        );

        final beefBurger = await FoodNameMatcher.matchLibrary(db, '牛肉汉堡');
        expect(beefBurger?.name, isNot('牛肉'));
        expect(beefBurger?.name, contains('汉堡'));
        expect(
          FoodNameMatcher.scoreCandidate(
            query: '牛肉汉堡',
            candidateName: '牛肉',
            candidateSource: 'cnf',
            candidateCategory: '肉蛋',
          ),
          isNull,
        );

        final chickenSandwich = await FoodNameMatcher.matchLibrary(db, '鸡扒三明治');
        expect(chickenSandwich?.name, isNot('生菜'));
        expect(chickenSandwich?.name, isNot('鸡胸肉'));
        if (chickenSandwich != null) {
          expect(chickenSandwich.name, contains('三明治'));
        }
        for (final raw in ['生菜', '鸡胸肉']) {
          expect(
            FoodNameMatcher.scoreCandidate(
              query: '鸡扒三明治',
              candidateName: raw,
              candidateSource: 'curated',
              candidateCategory: raw == '生菜' ? '蔬菜' : '肉蛋',
            ),
            isNull,
            reason: raw,
          );
        }

        final tunaSandwich = await FoodNameMatcher.matchLibrary(db, '金枪鱼三明治');
        expect(tunaSandwich?.name, isNot('金枪鱼'));
        expect(tunaSandwich?.name, contains('三明治'));
        expect(
          FoodNameMatcher.scoreCandidate(
            query: '金枪鱼三明治',
            candidateName: '金枪鱼',
            candidateSource: 'cnf',
            candidateCategory: '水产',
          ),
          isNull,
        );
        final topK = await FoodNameMatcher.matchTopK(db, '鸡胸肉三明治');
        expect(topK.any((c) => c.food.name == '鸡胸肉'), isFalse);
      },
    );
  });
}
