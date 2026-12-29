import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';

import 'dart:convert';

import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/recognition_progress.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/log/photo_flow_screen.dart';

class _FakePhotoAi extends AiService {
  _FakePhotoAi(this.result);

  final AiFoodResult result;

  @override
  Future<AiFoodResult> analyzeImage({
    required String path,
    required AiConfig config,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    onProgress?.call(
      const RecognitionProgress(stage: RecognitionStage.scanningText),
    );
    onProgress?.call(
      const RecognitionProgress(stage: RecognitionStage.generating),
    );
    return result;
  }
}

Future<void> _pump(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets(
    'photo flow fuses OCR and alternatives into library hit, nutrition and persistent meal photo',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final tmpRoot = Directory.systemTemp.createTempSync('qingka_mp_widget_');
      final supportDir = Directory('${tmpRoot.path}/support')..createSync();
      final pngBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );
      final fakeOriginal = File('${tmpRoot.path}/cache_photo.jpg')
        ..writeAsBytesSync(pngBytes);

      await tester.runAsync(() async {
        await db.addCustomFood(
          FoodsCompanion.insert(
            id: 'bk-spicy',
            name: '汉堡王大皇堡（天椒）',
            category: '主食',
            caloriesPer100g: 238,
            proteinPer100g: 13,
            fatPer100g: 13.5,
            carbsPer100g: 17,
            sodiumPer100g: 400,
            defaultPortionGrams: const Value(290),
            portionLabel: const Value('1个'),
            unitsJson: const Value('[{"label":"个","grams":290}]'),
            source: const Value('chain'),
          ),
        );
        await db.addCustomFood(
          FoodsCompanion.insert(
            id: 'bk-plain',
            name: '汉堡王大皇堡',
            category: '主食',
            caloriesPer100g: 220,
            proteinPer100g: 12,
            fatPer100g: 12,
            carbsPer100g: 18,
            sodiumPer100g: 380,
            defaultPortionGrams: const Value(290),
            portionLabel: const Value('1个'),
            unitsJson: const Value('[{"label":"个","grams":290}]'),
            source: const Value('chain'),
          ),
        );
      });
      addTearDown(() => tmpRoot.deleteSync(recursive: true));

      const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathChannel,
        (call) async {
          if (call.method == 'getApplicationSupportDirectory') {
            return supportDir.path;
          }
          return tmpRoot.path;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          pathChannel,
          null,
        ),
      );

      const pickerChannel = MethodChannel('plugins.flutter.io/image_picker');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pickerChannel,
        (call) async => fakeOriginal.path,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          pickerChannel,
          null,
        ),
      );

      // Model missed brand and guessed 999 kcal / 500g with an alternative.
      final ai = _FakePhotoAi(
        const AiFoodResult(
          local: true,
          ocrText: 'WHOPPER 大皇堡 3 2 辣 BURGER KING',
          items: [
            AiFoodItem(
              name: '牛肉汉堡',
              grams: 500,
              calories: 999,
              proteinG: 30,
              fatG: 30,
              carbsG: 80,
              sodiumMg: 500,
              alternatives: ['汉堡王大皇堡'],
              unit: '个',
              quantity: 1,
            ),
          ],
        ),
      );

      tester.view.physicalSize = const Size(440, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            aiServiceProvider.overrideWithValue(ai),
            aiConfigProvider.overrideWith(
              (ref) async => const AiConfig(
                baseUrl: '',
                model: '',
                apiKey: '',
                enabled: true,
                engine: AiEngine.local,
              ),
            ),
          ],
          child: MaterialApp(
            navigatorKey: navigatorKey,
            theme: AppTheme.light(),
            home: const Scaffold(body: Text('home')),
          ),
        ),
      );
      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => PhotoFlowScreen(
            mealType: 'lunch',
            day: DateTime(2026, 1, 15),
            initialSource: 'gallery',
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await _pump(tester);
      }

      expect(find.text('汉堡王大皇堡（天椒）'), findsWidgets);
      // Library unit 1个=290g and per-100g 238 kcal => 690 kcal (not 999).
      expect(find.textContaining('690'), findsWidgets);

      await tester.ensureVisible(find.textContaining('保存到午餐'));
      await _pump(tester);
      await tester.runAsync(() async {
        await tester.tap(find.textContaining('保存到午餐'), warnIfMissed: false);
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await _pump(tester);
      }

      final entries = await tester.runAsync(
        () => db.select(db.mealEntries).get(),
      );
      expect(entries, isNotNull);
      expect(entries!, hasLength(1));
      final saved = entries.single;
      expect(saved.foodId, 'bk-spicy');
      expect(saved.grams, closeTo(290, 0.01));
      expect(saved.unitLabel, '个');
      expect(saved.unitAmount, 1);
      expect(saved.calories, closeTo(238 * 2.9, 0.1));
      // No cropped bbox -> full photo fallback persisted into meal_photos/.
      expect(saved.photoPath, isNotNull);
      expect(saved.photoPath, contains('meal_photos'));
      expect(File(saved.photoPath!).existsSync(), isTrue);
    },
  );
}
