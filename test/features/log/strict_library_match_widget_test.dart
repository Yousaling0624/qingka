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
import 'package:qingka/core/services/online_food_search_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/recognition_progress_view.dart';
import 'package:qingka/features/log/custom_food_screen.dart';
import 'package:qingka/features/log/describe_log_screen.dart';
import 'package:qingka/features/log/photo_flow_screen.dart';

class _PhotoAi extends AiService {
  _PhotoAi(this.result);

  final AiFoodResult result;

  @override
  Future<AiFoodResult> analyzeImage({
    required String path,
    required AiConfig config,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    onProgress?.call(
      const RecognitionProgress(stage: RecognitionStage.encodingVision),
    );
    onProgress?.call(
      const RecognitionProgress(
        stage: RecognitionStage.generating,
        generatedTokens: 80,
        maxTokens: 700,
      ),
    );
    return result;
  }
}

class _DescribeAi extends AiService {
  _DescribeAi(this.result);

  final AiDescribeResult result;

  @override
  Future<AiDescribeResult> describeMeal({
    required String message,
    required List<AiFoodItem> draft,
    required AiConfig config,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    onProgress?.call(
      const RecognitionProgress(
        stage: RecognitionStage.generating,
        generatedTokens: 42,
        maxTokens: 900,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 150));
    return result;
  }
}

class _FakeOnlineSearch extends OnlineFoodSearchService {
  _FakeOnlineSearch(this.outcome);

  final OnlineFoodSearchOutcome outcome;
  final List<String> queries = [];

  @override
  Future<OnlineFoodSearchOutcome> search(String query, {int limit = 20}) async {
    queries.add(query);
    return outcome;
  }
}

Future<void> _seedFood(
  AppDatabase db, {
  required String id,
  required String name,
  double calories = 116,
  double protein = 2.6,
  double fat = 0.3,
  double carbs = 25.9,
  double portionGrams = 150,
  String portionLabel = '1碗',
}) {
  return db.addCustomFood(
    FoodsCompanion.insert(
      id: id,
      name: name,
      category: '主食',
      caloriesPer100g: calories,
      proteinPer100g: protein,
      fatPer100g: fat,
      carbsPer100g: carbs,
      sodiumPer100g: 2,
      defaultPortionGrams: Value(portionGrams),
      portionLabel: Value(portionLabel),
      source: const Value('cnf'),
    ),
  );
}

Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 80));
  }
}

Finder _chipFor(String name) => find.ancestor(
  of: find.textContaining(name),
  matching: find.byType(ActionChip),
);

const _localConfig = AiConfig(
  baseUrl: '',
  model: '',
  apiKey: '',
  enabled: true,
  engine: AiEngine.local,
);

Future<void> _mockGallery(WidgetTester tester, File tmp) async {
  await tester.runAsync(() => tmp.writeAsBytes(const [1, 2, 3]));
  addTearDown(() async {
    if (await tmp.exists()) await tmp.delete();
  });
  const channel = MethodChannel('plugins.flutter.io/image_picker');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    channel,
    (call) async => tmp.path,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    ),
  );
}

void main() {
  testWidgets(
    'photo strict matching blocks ai creation and binds via Top-K chip',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.runAsync(() async {
        await _seedFood(db, id: 'rice', name: '米饭', calories: 116);
        await _seedFood(
          db,
          id: 'cold-noodle',
          name: '鸡丝凉面',
          calories: 145,
          protein: 9,
          fat: 4,
          carbs: 20,
          portionGrams: 250,
          portionLabel: '1份',
        );
      });
      await _mockGallery(
        tester,
        File(
          '${Directory.systemTemp.path}/qk_strict_photo_${DateTime.now().microsecondsSinceEpoch}.jpg',
        ),
      );

      final ai = _PhotoAi(
        const AiFoodResult(
          mock: false,
          local: true,
          items: [
            AiFoodItem(
              name: '米饭',
              grams: 200,
              calories: 230,
              proteinG: 5.2,
              fatG: 0.6,
              carbsG: 51.8,
              sodiumMg: 4,
              confidence: 0.8,
            ),
            AiFoodItem(
              name: '秘制鸡丝凉面特调',
              grams: 200,
              calories: 290,
              proteinG: 18,
              fatG: 8,
              carbsG: 40,
              sodiumMg: 640,
              confidence: 0.5,
            ),
          ],
        ),
      );

      tester.view.physicalSize = const Size(420, 2800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            aiServiceProvider.overrideWithValue(ai),
            aiConfigProvider.overrideWith((ref) async => _localConfig),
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
      await _pumpFrames(tester, 25);
      expect(tester.takeException(), isNull);

      expect(find.text('米饭'), findsWidgets);
      expect(find.text('待确认 · 请匹配食物库'), findsOneWidget);
      expect(find.text('搜索食物库'), findsOneWidget);
      expect(find.text('联网搜索营养'), findsOneWidget);
      expect(find.text('仅本次记录'), findsOneWidget);

      final foodsBefore = await tester.runAsync(() => db.getAllFoods());
      expect(foodsBefore!.where((f) => f.source == 'ai'), isEmpty);

      final chipFinder = _chipFor('鸡丝凉面');
      expect(chipFinder, findsWidgets);
      await tester.tap(chipFinder.first);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('待确认 · 请匹配食物库'), findsNothing);

      await tester.tap(find.textContaining('保存到午餐'));
      await _pumpFrames(tester, 12);
      final entries = await tester.runAsync(
        () => db.select(db.mealEntries).get(),
      );
      expect(entries, hasLength(2));
      expect(entries![0].foodId, 'rice');
      expect(entries[1].foodId, 'cold-noodle');
      expect(entries[1].name, '鸡丝凉面');
      final allFoods = await tester.runAsync(() => db.getAllFoods());
      expect(allFoods!.where((f) => f.source == 'ai'), isEmpty);
    },
  );

  testWidgets('photo save guard offers log-only without polluting food library', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await _mockGallery(
      tester,
      File(
        '${Directory.systemTemp.path}/qk_guard_photo_${DateTime.now().microsecondsSinceEpoch}.jpg',
      ),
    );

    final ai = _PhotoAi(
      const AiFoodResult(
        mock: false,
        local: true,
        items: [
          AiFoodItem(
            name: '绝无仅有私房怪味煲',
            grams: 300,
            calories: 520,
            proteinG: 22,
            fatG: 25,
            carbsG: 45,
            sodiumMg: 700,
          ),
        ],
      ),
    );

    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          aiServiceProvider.overrideWithValue(ai),
          aiConfigProvider.overrideWith((ref) async => _localConfig),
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
          mealType: 'dinner',
          day: DateTime(2026, 1, 15),
          initialSource: 'gallery',
        ),
      ),
    );
    await _pumpFrames(tester, 25);
    expect(tester.takeException(), isNull);
    expect(find.text('待确认 · 请匹配食物库'), findsOneWidget);

    await tester.tap(find.textContaining('保存到晚餐'));
    await _pumpFrames(tester, 6);
    expect(find.text('全部仅本次记录'), findsOneWidget);

    await tester.tap(find.text('全部仅本次记录'));
    await _pumpFrames(tester, 15);

    final entries = await tester.runAsync(
      () => db.select(db.mealEntries).get(),
    );
    expect(entries, hasLength(1));
    expect(entries!.single.foodId, isNull);
    expect(entries.single.name, '绝无仅有私房怪味煲');
    expect(await tester.runAsync(() => db.getAllFoods()), isEmpty);
  });

  testWidgets(
    'photo online search adopts candidate into library via card button',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await _mockGallery(
        tester,
        File(
          '${Directory.systemTemp.path}/qk_online_photo_${DateTime.now().microsecondsSinceEpoch}.jpg',
        ),
      );

      const onlineCandidate = OnlineFoodCandidate(
        name: '私房怪味煲',
        brand: '测试品牌',
        caloriesPer100g: 165,
        proteinPer100g: 11,
        fatPer100g: 7,
        carbsPer100g: 15,
        sodiumPer100g: 320,
        source: 'off',
      );
      final online = _FakeOnlineSearch(
        const OnlineFoodSearchOutcome(items: [onlineCandidate]),
      );
      final ai = _PhotoAi(
        const AiFoodResult(
          mock: false,
          local: true,
          items: [
            AiFoodItem(
              name: '私房怪味煲',
              grams: 300,
              calories: 495,
              proteinG: 33,
              fatG: 21,
              carbsG: 45,
              sodiumMg: 960,
            ),
          ],
        ),
      );

      tester.view.physicalSize = const Size(420, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            aiServiceProvider.overrideWithValue(ai),
            onlineFoodSearchServiceProvider.overrideWithValue(online),
            aiConfigProvider.overrideWith((ref) async => _localConfig),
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
      await _pumpFrames(tester, 25);
      expect(find.text('联网搜索营养'), findsOneWidget);

      await tester.tap(find.text('联网搜索营养'));
      await _pumpFrames(tester, 15);
      expect(find.text('仅本次采纳'), findsOneWidget);
      await tester.tap(find.text('仅本次采纳'));
      await _pumpFrames(tester, 10);

      expect(find.text('采纳联网营养'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '存入食物库'));
      await _pumpFrames(tester, 15);

      expect(find.text('待确认 · 请匹配食物库'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      final saveBtn = find.textContaining('保存到午餐');
      await tester.ensureVisible(saveBtn);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(saveBtn);
      await _pumpFrames(tester, 12);

      final foods = await tester.runAsync(() => db.getAllFoods());
      expect(foods, hasLength(1));
      expect(foods!.single.source, 'custom');
      expect(foods.single.caloriesPer100g, closeTo(165, 0.01));
      final entries = await tester.runAsync(
        () => db.select(db.mealEntries).get(),
      );
      expect(entries!.single.foodId, foods.single.id);
    },
  );

  testWidgets(
    'describe strict mode shows progress bubble and binds via chip tap',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.runAsync(() async {
        await _seedFood(
          db,
          id: 'cutlet',
          name: '鸡排',
          calories: 200,
          protein: 18,
          fat: 10,
          carbs: 5,
          portionGrams: 120,
          portionLabel: '1块',
        );
      });
      final ai = _DescribeAi(
        const AiDescribeResult(
          local: true,
          items: [
            AiFoodItem(
              name: '鸡排盖饭',
              grams: 350,
              calories: 520,
              proteinG: 28,
              fatG: 18,
              carbsG: 60,
              sodiumMg: 600,
            ),
          ],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          aiServiceProvider.overrideWithValue(ai),
          aiConfigProvider.overrideWith((ref) async => _localConfig),
        ],
      );
      addTearDown(container.dispose);

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: DescribeLogScreen(
              mealType: 'lunch',
              day: DateTime(2026, 1, 15),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.enterText(find.byType(TextField).last, '午餐吃了鸡排盖饭');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.bySemanticsLabel('发送'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(RecognitionProgressView), findsOneWidget);
      expect(find.textContaining('已耗时'), findsWidgets);
      await _pumpFrames(tester, 25);

      expect(tester.takeException(), isNull);
      expect(find.text('待确认 · 请匹配食物库'), findsOneWidget);
      final chip = _chipFor('鸡排');
      expect(chip, findsWidgets);
      await tester.tap(chip.first);
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('待确认 · 请匹配食物库'), findsNothing);
      final allFoods = await tester.runAsync(() => db.getAllFoods());
      expect(allFoods!.where((f) => f.source == 'ai'), isEmpty);
    },
  );

  testWidgets('custom food online search fills per-100g nutrition fields', (
    tester,
  ) async {
    const candidate = OnlineFoodCandidate(
      name: '低糖豆乳',
      brand: '植选',
      caloriesPer100g: 36,
      proteinPer100g: 3.6,
      fatPer100g: 1.5,
      carbsPer100g: 1.8,
      sodiumPer100g: 20,
      source: 'cdc',
    );
    final online = _FakeOnlineSearch(
      const OnlineFoodSearchOutcome(items: [candidate]),
    );
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    tester.view.physicalSize = const Size(390, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          onlineFoodSearchServiceProvider.overrideWithValue(online),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const CustomFoodScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField).first, '豆乳');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('联网搜索'));
    await _pumpFrames(tester, 15);

    expect(find.text('植选 低糖豆乳'), findsOneWidget);
    expect(find.text('中国疾控营养库'), findsOneWidget);
    await tester.tap(find.text('仅本次采纳'));
    await _pumpFrames(tester, 10);

    expect(
      find.text('已从${candidate.sourceLabel}填入营养（每100g），可继续调整后保存'),
      findsOneWidget,
    );
    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .map((w) => w.controller?.text)
        .toList();
    expect(
      fields,
      containsAll(<String>['低糖豆乳', '36', '3.6', '1.5', '1.8', '20']),
    );
    expect(online.queries, contains('豆乳'));
  });

  testWidgets(
    'RecognitionProgressView renders tokens, timer and stages across sizes/themes without overflow',
    (tester) async {
      for (final dark in [false, true]) {
        for (final size in [const Size(360, 640), const Size(390, 844)]) {
          for (final scale in [1.0, 1.5]) {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            const home = Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: RecognitionProgressView(
                    isPhoto: true,
                    isLocal: true,
                    progress: RecognitionProgress(
                      stage: RecognitionStage.generating,
                      generatedTokens: 120,
                      maxTokens: 700,
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpWidget(
              MaterialApp(
                theme: dark ? AppTheme.dark() : AppTheme.light(),
                home: home,
              ),
            );
            await tester.pump(const Duration(milliseconds: 1100));
            expect(find.textContaining('120'), findsWidgets);
            expect(find.textContaining('已耗时'), findsOneWidget);
            expect(find.text('加载本地模型'), findsOneWidget);
            expect(find.text('生成识别结果'), findsOneWidget);
            expect(tester.takeException(), isNull);
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
            tester.platformDispatcher.clearTextScaleFactorTestValue();
          }
        }
      }
    },
  );
}
