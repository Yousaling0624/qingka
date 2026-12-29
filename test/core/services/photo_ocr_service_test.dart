import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/food_library_service.dart';
import 'package:qingka/core/services/photo_ocr_service.dart';

void main() {
  group('PhotoOcrService.cleanOcrText', () {
    test(
      'keeps brand, product, flavour and net weight while removing noise',
      () {
        final raw =
            '''
WHOPPER 大皇堡
3 2 辣
BURGER KING
6901234567890123
净含量 290g
配料表
营养成分表
★★★★
生产日期：2026-10-01
天椒口味 辣
'''
                .trim();
        final cleaned = PhotoOcrService.cleanOcrText(raw);
        expect(cleaned, contains('WHOPPER'));
        expect(cleaned, contains('大皇堡'));
        expect(cleaned, contains('BURGER KING'));
        expect(cleaned, isNot(contains('6901234567890123')));
        expect(cleaned, isNot(contains('配料表')));
        expect(cleaned, isNot(contains('2026-10-01')));
        expect(cleaned, isNot(contains('★')));
        expect(cleaned.length, lessThanOrEqualTo(PhotoOcrService.maxChars));
      },
    );

    test('returns empty for empty or pure-digit input and caps maxChars', () {
      expect(PhotoOcrService.cleanOcrText(''), isEmpty);
      expect(PhotoOcrService.cleanOcrText('   \n 12345678\n  '), isEmpty);
      final longText = List.filled(80, '汉堡王大皇堡').join('\n');
      final cleaned = PhotoOcrService.cleanOcrText(longText);
      expect(cleaned.length, lessThanOrEqualTo(PhotoOcrService.maxChars));
    });
  });

  group('PhotoOcrService runtime safety', () {
    test(
      'extractText survives timeout and exceptions and returns empty',
      () async {
        final slow = PhotoOcrService(
          recognizeRaw: (_) => Future<String>.delayed(
            PhotoOcrService.timeout + const Duration(seconds: 2),
            () => '迟到文本',
          ),
        );
        expect(await slow.extractText('x.jpg'), isEmpty);

        final broken = PhotoOcrService(
          recognizeRaw: (_) async => throw StateError('mlkit unavailable'),
        );
        expect(await broken.extractText('x.jpg'), isEmpty);
        expect(await broken.extractText(''), isEmpty);
      },
    );

    test(
      'extractText uses injected raw recognizer and cleans output',
      () async {
        final service = PhotoOcrService(
          recognizeRaw: (_) async => 'BURGER KING 大皇堡\n6901234567890123',
        );
        final text = await service.extractText('a.jpg');
        expect(text, contains('BURGER KING'));
        expect(text, isNot(contains('6901234567890123')));
      },
    );
  });

  group('extractOcrFoodCandidates and strict fusion', () {
    late AppDatabase db;
    late Directory tempDir;

    Future<void> insertBurger(
      String id,
      String name, {
      double calories = 224,
      int gramsPerPiece = 290,
    }) {
      return db.addCustomFood(
        FoodsCompanion.insert(
          id: id,
          name: name,
          category: '主食',
          caloriesPer100g: calories,
          proteinPer100g: 13,
          fatPer100g: 13.5,
          carbsPer100g: 17,
          sodiumPer100g: 400,
          defaultPortionGrams: Value(gramsPerPiece.toDouble()),
          portionLabel: const Value('1个'),
          unitsJson: Value('[{"label":"个","grams":$gramsPerPiece}]'),
          source: const Value('chain'),
        ),
      );
    }

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      tempDir = Directory.systemTemp.createTempSync('qingka_ocr_test_');
      await insertBurger('bk-whopper', '汉堡王大皇堡', calories: 220);
      await insertBurger('bk-whopper-spicy', '汉堡王大皇堡（天椒）', calories: 238);
      await insertBurger('bk-jr', '汉堡王小皇堡', calories: 180);
    });

    tearDown(() async {
      await db.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test(
      'OCR text "WHOPPER 大皇堡 3 2 辣 BURGER KING" recalls 汉堡王大皇堡（天椒）',
      () async {
        final service = PhotoOcrService();
        final cleaned = PhotoOcrService.cleanOcrText(
          'WHOPPER\n大皇堡\n3 2 辣\nBURGER KING',
        );
        expect(cleaned, isNotEmpty);

        final candidates = await service.extractOcrFoodCandidates(db, cleaned);
        expect(candidates, isNotEmpty);
        final top = candidates.first.food;
        expect(top.name, '汉堡王大皇堡（天椒）');
      },
    );

    test(
      'OCR hit overrides generic model label (汉堡) in strict matching',
      () async {
        final library = FoodLibraryService(db, AiService());
        final resolved = await library.resolveStrictItems(const [
          AiFoodItem(
            name: '汉堡',
            grams: 200,
            calories: 450,
            proteinG: 20,
            fatG: 20,
            carbsG: 40,
            sodiumMg: 700,
            unit: '个',
            quantity: 1,
            alternatives: ['鸡肉汉堡', '牛肉汉堡'],
          ),
        ], ocrText: 'WHOPPER 大皇堡 3 2 辣 BURGER KING');
        expect(resolved.single.matched, isTrue);
        expect(resolved.single.item.name, '汉堡王大皇堡（天椒）');
        expect(resolved.single.item.foodId, 'bk-whopper-spicy');
        expect(resolved.single.item.fromLibrary, isTrue);
        // 1 个 = 290g -> 238 * 2.9
        expect(resolved.single.item.grams, closeTo(290, 0.01));
        expect(resolved.single.item.calories, closeTo(238 * 2.9, 0.1));
        expect(resolved.single.item.unit, '个');
        expect(resolved.single.item.quantity, 1);
      },
    );

    test(
      'alternatives recall food in non-strict resolution and keep unit portion',
      () async {
        final library = FoodLibraryService(db, AiService());
        final resolved = await library.resolveRecognizedItems(const [
          AiFoodItem(
            name: '奇脆炭烧牛肉堡特调X',
            grams: 260,
            calories: 999,
            proteinG: 0,
            fatG: 0,
            carbsG: 0,
            sodiumMg: 0,
            alternatives: ['汉堡王大皇堡（天椒）', '汉堡王大皇堡'],
            unit: '个',
            quantity: 1,
          ),
        ]);
        expect(resolved.single.fromLibrary, isTrue);
        expect(
          resolved.single.foodId,
          isIn(['bk-whopper-spicy', 'bk-whopper']),
        );
        // 1 个 = 290g from food library unit, recomputing per-100g calories.
        expect(resolved.single.grams, closeTo(290, 0.01));
      },
    );

    test('unmatched item merges alternatives Top-K into deduplicated candidate chips', () async {
      final library = FoodLibraryService(db, AiService());
      final resolved = await library.resolveStrictItems(const [
        AiFoodItem(
          name: '外星秘制奇脆能量堡X',
          grams: 250,
          calories: 600,
          proteinG: 20,
          fatG: 25,
          carbsG: 60,
          sodiumMg: 900,
          alternatives: ['汉堡王大皇堡（天椒）', '汉堡小皇堡'],
        ),
      ]);
      expect(resolved.single.matched, isFalse);
      expect(resolved.single.candidates, isNotEmpty);
      final ids = resolved.single.candidates.map((c) => c.food.id).toSet();
      expect(ids, contains('bk-whopper-spicy'));
      expect(ids, contains('bk-jr'));
      expect(ids.length, resolved.single.candidates.length);
    });
  });
}
