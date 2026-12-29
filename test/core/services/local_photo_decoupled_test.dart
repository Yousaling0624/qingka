import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/recognition_progress.dart';
import 'package:qingka/core/repositories/meal_log_repository.dart';
import 'package:qingka/core/services/ai_prompts.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/food_library_service.dart';
import 'package:qingka/core/services/photo_crop_service.dart';
import 'package:qingka/core/services/photo_ocr_service.dart';
import 'package:qingka/core/services/local_model_runtime.dart';

import '../../support/local_model_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AiFoodItem alternatives JSON serialization', () {
    test(
      'round-trips alternatives, unit and quantity; tolerates legacy JSON',
      () {
        const item = AiFoodItem(
          name: '汉堡王大皇堡（天椒）',
          grams: 290,
          calories: 680,
          proteinG: 35,
          fatG: 38,
          carbsG: 42,
          sodiumMg: 1200,
          alternatives: ['汉堡王大皇堡', '汉堡小皇堡'],
          unit: '个',
          quantity: 1,
          bbox: [0.1, 0.2, 0.5, 0.4],
        );
        final decoded = AiFoodItem.fromJson(item.toJson());
        expect(decoded.alternatives, item.alternatives);
        expect(decoded.unit, '个');
        expect(decoded.quantity, 1);
        expect(decoded.name, item.name);

        final legacy = AiFoodItem.fromJson({
          'name': '米饭',
          'grams': 150,
          'calories': 174,
        });
        expect(legacy.alternatives, isEmpty);
        expect(legacy.proteinG, 0);
      },
    );
  });

  group('Local photo recognition with decoupled nutrition and OCR prompt', () {
    late AppDatabase db;
    late Directory tempDir;
    late String imagePath;
    late String supportPath;

    const noKey = AiConfig(
      baseUrl: 'https://example.com/v1',
      model: 'test-model',
      apiKey: '',
      enabled: true,
    );

    // 1x1 PNG pixel.
    final pngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      tempDir = Directory.systemTemp.createTempSync('qingka_decoupled_');
      imagePath = '${tempDir.path}/cache_photo.jpg';
      // Not a JPEG header, so persistOriginalPhoto re-encodes losslessly.
      File(imagePath).writeAsBytesSync(pngBytes);
      supportPath = '${tempDir.path}/support';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async {
              if (call.method == 'getApplicationSupportDirectory') {
                return supportPath;
              }
              return tempDir.path;
            },
          );
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
      await db.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('local model parses 5-nutrition-free JSON with alternatives, unit and quantity, '
        'receives OCR text and emits scanningText progress', () async {
      final runtime = FakeLocalRuntime();
      List<LocalPromptMessage>? captured;
      runtime.onComplete = (tier, messages) async {
        captured = messages;
        return '{"dishes":[{"name":"大皇堡","alternatives":["汉堡王大皇堡（天椒）","汉堡王大皇堡"],"unit":"个","quantity":1,"grams":250,"confidence":0.82,"bbox":[0.1,0.1,0.6,0.7]}]}';
      };
      final store = FakeLocalStore(installed: {LocalModelTier.standard});
      final local = makeLocalModelService(db, runtime: runtime, store: store);
      addTearDown(local.dispose);
      await db.setSetting(
        SettingsKeys.localModelTier,
        LocalModelTier.standard.name,
      );
      await local.initialize();

      final ocr = PhotoOcrService(
        recognizeRaw: (_) async => 'WHOPPER 大皇堡 3 2 辣 BURGER KING',
      );
      final ai = AiService(localModel: local, photoOcrService: ocr);
      final stages = <RecognitionStage>[];
      final result = await ai.analyzeImage(
        path: imagePath,
        config: noKey.copyWith(engine: AiEngine.local),
        onProgress: (p) => stages.add(p.stage),
      );

      expect(stages, contains(RecognitionStage.scanningText));
      expect(stages.first, RecognitionStage.preparingImage);
      expect(
        stages.indexOf(RecognitionStage.scanningText),
        greaterThan(stages.indexOf(RecognitionStage.preparingImage)),
      );

      expect(captured, isNotNull);
      expect(captured!.first.text, AiPrompts.localPhotoSystem);
      expect(captured!.first.text, isNot(contains('营养估算助手')));
      expect(captured!.last.text, contains('WHOPPER'));
      expect(captured!.last.text, contains('大皇堡'));
      expect(captured!.last.text, contains('请优先结合这些文字'));

      final item = result.items.single;
      expect(item.name, '大皇堡');
      expect(item.calories, 0);
      expect(item.proteinG, 0);
      expect(item.alternatives, ['汉堡王大皇堡（天椒）', '汉堡王大皇堡']);
      expect(item.unit, '个');
      expect(item.quantity, 1);
      expect(item.grams, 250);
      expect(result.ocrText, contains('WHOPPER'));
      expect(result.local, isTrue);
    });

    test('cloud photo path keeps original prompt untouched', () async {
      // Without cloud key and without local model, mock result is returned.
      final ai = AiService(
        photoOcrService: PhotoOcrService(recognizeRaw: (_) async => ''),
      );
      final result = await ai.analyzeImage(path: imagePath, config: noKey);
      expect(result.mock, isTrue);
      expect(AiPrompts.photoInstruction, isNot(contains('alternatives')));
      expect(AiPrompts.system, contains('calories'));
    });

    test('multi-path strict fusion uses OCR when model is wrong, library unit grams and per-100g nutrition', () async {
      Future<void> seed(
        String id,
        String name,
        double cal, {
        int unitGrams = 290,
      }) {
        return db.addCustomFood(
          FoodsCompanion.insert(
            id: id,
            name: name,
            category: '主食',
            caloriesPer100g: cal,
            proteinPer100g: 13,
            fatPer100g: 13.5,
            carbsPer100g: 17,
            sodiumPer100g: 400,
            defaultPortionGrams: Value(unitGrams.toDouble()),
            portionLabel: const Value('1个'),
            unitsJson: Value('[{"label":"个","grams":$unitGrams}]'),
            source: const Value('chain'),
          ),
        );
      }

      await seed('spicy', '汉堡王大皇堡（天椒）', 238);
      await seed('plain', '汉堡王大皇堡', 220);
      final library = FoodLibraryService(db, AiService());

      // Model got generic label and guessed grams=300 and wrong 999 kcal.
      final resolved = await library.resolveStrictItems(const [
        AiFoodItem(
          name: '汉堡',
          grams: 300,
          calories: 999,
          proteinG: 99,
          fatG: 99,
          carbsG: 99,
          sodiumMg: 99,
          alternatives: ['麦当劳巨无霸'],
          unit: '个',
          quantity: 2,
        ),
      ], ocrText: 'WHOPPER 大皇堡 3 2 辣 BURGER KING');

      final item = resolved.single.item;
      expect(item.foodId, 'spicy');
      // 2 个 × 290g = 580g (library unit wins over model's 300g).
      expect(item.grams, closeTo(580, 0.01));
      expect(item.unit, '个');
      expect(item.quantity, 2);
      expect(item.calories, closeTo(238 * 5.8, 0.1));
      expect(item.proteinG, closeTo(13 * 5.8, 0.1));
      expect(item.sodiumMg, closeTo(400 * 5.8, 0.1));
      expect(item.alternatives, contains('麦当劳巨无霸'));
    });

    test('persistOriginalPhoto saves to meal_photos and recordPhotoItems keeps persistent path', () async {
      final cropService = PhotoCropService();
      final persisted = await cropService.persistOriginalPhoto(imagePath);
      expect(persisted, isNotNull);
      expect(File(persisted!).existsSync(), isTrue);
      expect(persisted, contains('meal_photos'));

      // Simulate OS clearing the image_picker cache directory.
      File(imagePath).deleteSync();
      expect(File(imagePath).existsSync(), isFalse);
      expect(File(persisted).existsSync(), isTrue);

      final library = FoodLibraryService(db, AiService());
      final repo = MealLogRepository(db, () => DateTime(2026, 12, 29, 12));
      await repo.recordPhotoItems(
        items: const [
          AiFoodItem(
            name: '自定义堡',
            grams: 290,
            calories: 580,
            proteinG: 30,
            fatG: 20,
            carbsG: 50,
            sodiumMg: 800,
            unit: '个',
            quantity: 1,
          ),
        ],
        eatenAt: DateTime(2026, 12, 29, 12),
        mealType: 'lunch',
        mock: false,
        library: library,
        fallbackPhotoPath: persisted,
      );
      final rows = await db.select(db.mealEntries).get();
      expect(rows.single.photoPath, persisted);
      expect(rows.single.unitLabel, '个');
      expect(rows.single.unitAmount, 1);
      expect(rows.single.unitGrams, closeTo(290, 0.01));
    });
  });
}
