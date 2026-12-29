import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/recognition_progress.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/log/photo_flow_screen.dart';

class _StubPhotoAiService extends AiService {
  _StubPhotoAiService(this.result);

  final AiFoodResult result;
  int analyzeCalls = 0;

  @override
  Future<AiFoodResult> analyzeImage({
    required String path,
    required AiConfig config,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    analyzeCalls++;
    return result;
  }
}

Future<void> _insertChainFood(
  AppDatabase db, {
  required String id,
  required String name,
  required double calories,
  required String source,
}) {
  return db.addCustomFood(
    FoodsCompanion.insert(
      id: id,
      name: name,
      category: '主食',
      caloriesPer100g: calories / 290 * 100,
      proteinPer100g: 10.7,
      fatPer100g: 13.1,
      carbsPer100g: 17.2,
      sodiumPer100g: 344.8,
      defaultPortionGrams: const Value(290),
      portionLabel: const Value('1个'),
      unitsJson: const Value('[{"label":"个","grams":290}]'),
      source: Value(source),
    ),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 25; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets(
    'photo recognition resolves 大皇堡辣味汉堡 to library 天椒 Whopper without duplicate ai food',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.runAsync(() async {
        await _insertChainFood(
          db,
          id: 'whopper',
          name: '汉堡王大皇堡',
          calories: 649.9,
          source: 'chain',
        );
        await _insertChainFood(
          db,
          id: 'whopper-spicy',
          name: '汉堡王大皇堡（天椒）',
          calories: 689.9,
          source: 'estimate',
        );
      });

      final tmpFile = File(
        '${Directory.systemTemp.path}/qingka_test_whopper_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await tester.runAsync(() => tmpFile.writeAsBytes(const [1, 2, 3]));
      addTearDown(() async {
        if (await tmpFile.exists()) await tmpFile.delete();
      });

      const channel = MethodChannel('plugins.flutter.io/image_picker');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => tmpFile.path,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      final ai = _StubPhotoAiService(
        const AiFoodResult(
          mock: false,
          items: [
            AiFoodItem(
              name: '大皇堡辣味汉堡',
              grams: 290,
              calories: 680,
              proteinG: 30,
              fatG: 36,
              carbsG: 52,
              sodiumMg: 1150,
              confidence: 0.7,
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
                baseUrl: 'https://example.com/v1',
                model: 'm',
                apiKey: 'sk-test',
                enabled: true,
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
      // Initial post-frame picker runs async pickImage + analyzeImage + DB
      // lookup: pump frames inside real async blocks so IO can complete.
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await _settle(tester);
      }

      expect(ai.analyzeCalls, 1);
      expect(find.text('汉堡王大皇堡（天椒）'), findsOneWidget);
      expect(find.text('大皇堡辣味汉堡'), findsNothing);

      // Save the meal and verify meal_entries links to library food id.
      await tester.tap(find.textContaining('保存到午餐'));
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await _settle(tester);
      }

      final entries = await tester.runAsync(
        () => db.select(db.mealEntries).get(),
      );
      expect(entries, hasLength(1));
      expect(entries!.single.foodId, 'whopper-spicy');
      expect(entries.single.name, '汉堡王大皇堡（天椒）');
      expect(entries.single.calories, closeTo(689.9, 0.1));

      final foods = await tester.runAsync(() => db.getAllFoods());
      expect(foods!.where((f) => f.source == 'ai'), isEmpty);
      expect(foods.any((f) => f.name == '大皇堡辣味汉堡'), isFalse);
    },
  );
}
