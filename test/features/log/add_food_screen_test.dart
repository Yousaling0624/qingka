import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/utils/food_history.dart';
import 'package:qingka/core/widgets/bento.dart';
import 'package:qingka/features/log/add_food_screen.dart';

import '../../support/fixtures.dart';

DateTime _day = DateTime(2026, 1, 15);

Widget _app({
  required List<Food> foods,
  ThemeData? theme,
  FoodHistory history = FoodHistory.empty,
  AppDatabase? db,
}) {
  return ProviderScope(
    overrides: [
      foodSearchResultsProvider.overrideWith((ref) => Stream.value(foods)),
      foodHistoryProvider.overrideWith((ref) => Stream.value(history)),
      if (db != null) databaseProvider.overrideWithValue(db),
    ],
    child: MaterialApp(
      theme: theme ?? AppTheme.light(),
      home: AddFoodScreen(mealType: 'breakfast', day: _day),
    ),
  );
}

void _useViewport(WidgetTester tester, Size size, {double textScale = 1}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

TextField _field(WidgetTester tester, String label) {
  return tester
      .widgetList<TextField>(find.byType(TextField))
      .firstWhere((field) => field.decoration?.labelText == label);
}

void main() {
  testWidgets('row shows default-unit calories and opens the unit sheet', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 2400));
    final bun = makeFood(
      name: '馒头',
      caloriesPer100g: 223,
      proteinPer100g: 7,
      fatPer100g: 1.1,
      carbsPer100g: 47,
      sodiumPer100g: 165,
      defaultPortionGrams: 50,
      portionLabel: '1个',
      unitsJson: '[{"label":"个","grams":50},{"label":"小个","grams":30}]',
    );

    await tester.pumpWidget(_app(foods: [bun]));
    await tester.pumpAndSettle();

    expect(find.text('馒头'), findsOneWidget);
    expect(find.textContaining('111.5 kcal/1个'), findsOneWidget);
    expect(find.textContaining('每100g 223 kcal · 精选'), findsOneWidget);
    expect(find.byTooltip('快速添加 1个'), findsOneWidget);

    await tester.tap(find.text('馒头'));
    await tester.pumpAndSettle();

    // The detail sheet names where the nutrition numbers come from.
    expect(find.textContaining('营养来源：精选食物库'), findsOneWidget);
    expect(find.textContaining('按常见家常做法与份量整理'), findsOneWidget);

    // Unit chips: grams plus the food's own units.
    expect(find.text('克'), findsOneWidget);
    expect(find.text('个'), findsWidgets);
    expect(find.text('小个'), findsOneWidget);
    expect(find.text('添加到早餐'), findsOneWidget);
    expect(find.text('111.5 kcal'), findsOneWidget);

    final amount = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '数量',
    );
    expect(amount, findsOneWidget);
    expect(_field(tester, '数量').controller!.text, '1');

    // 2 units × 50 g = 100 g, 223 kcal.
    await tester.enterText(amount, '2');
    await tester.pump();
    expect(find.text('223 kcal'), findsOneWidget);
    expect(find.text('≈ 100 g'), findsOneWidget);

    // Switching to grams preserves the same physical portion.
    await tester.tap(find.text('克'));
    await tester.pump();
    expect(_field(tester, '数量').controller!.text, '100');
    expect(find.text('223 kcal'), findsOneWidget);

    // Absurd pasted input is rejected before it can reach the preview.
    await tester.enterText(amount, '1000000000');
    await tester.pump();
    expect(_field(tester, '数量').controller!.text, '100');

    // Zero is blocked by validation rather than silently replaced.
    await tester.enterText(amount, '0');
    await tester.pump();
    expect(find.text('份量需大于 0'), findsOneWidget);
    final addButton = tester.widget<PillButton>(
      find.widgetWithText(PillButton, '添加到早餐'),
    );
    expect(addButton.onPressed, isNull);
  });

  testWidgets('portion sheet edits per-unit grams and logs snapshot', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    _useViewport(tester, const Size(390, 2400));
    final congee = makeFood(
      id: 'congee',
      name: '皮蛋瘦肉粥',
      caloriesPer100g: 40,
      proteinPer100g: 2.5,
      fatPer100g: 1.2,
      carbsPer100g: 5,
      sodiumPer100g: 180,
      defaultPortionGrams: 300,
      portionLabel: '1碗',
      unitsJson: '[{"label":"碗","grams":300}]',
    );

    await tester.pumpWidget(_app(foods: [congee], db: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('皮蛋瘦肉粥'));
    await tester.pumpAndSettle();

    final unitGrams = find.byKey(const Key('unit-grams-input'));
    expect(unitGrams, findsOneWidget);
    final amount = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '数量',
    );
    await tester.enterText(amount, '4');
    await tester.pump();
    expect(find.text('≈ 1200 g'), findsOneWidget);
    expect(find.text('480 kcal'), findsOneWidget);

    await tester.enterText(unitGrams, '250');
    await tester.pump();
    expect(find.text('≈ 1000 g'), findsOneWidget);
    expect(find.text('400 kcal'), findsOneWidget);

    await tester.enterText(unitGrams, '0');
    await tester.pump();
    final addButton = tester.widget<PillButton>(
      find.widgetWithText(PillButton, '添加到早餐'),
    );
    expect(addButton.onPressed, isNull);
  });

  testWidgets('portion sheet fits a small screen at 1.5x text scale', (
    tester,
  ) async {
    _useViewport(tester, const Size(360, 640), textScale: 1.5);
    final egg = makeFood(
      name: '鸡蛋',
      caloriesPer100g: 139,
      proteinPer100g: 13.1,
      fatPer100g: 8.6,
      carbsPer100g: 2.4,
      sodiumPer100g: 131.5,
      defaultPortionGrams: 50,
      portionLabel: '1个',
      unitsJson: '[{"label":"个","grams":50}]',
    );

    await tester.pumpWidget(_app(foods: [egg], theme: AppTheme.dark()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('鸡蛋'));
    await tester.pumpAndSettle();

    expect(find.text('添加到早餐'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('最近 and 常吃 chips show history and empty states', (tester) async {
    _useViewport(tester, const Size(390, 1600));
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1, 12);
    final twoDaysAgo = DateTime(now.year, now.month, now.day - 2, 8);
    final rice = makeFood(id: 'food-rice', name: '米饭', portionLabel: '1 碗');
    final egg = makeFood(id: 'food-egg', name: '鸡蛋', portionLabel: '1 个');
    final history = FoodHistory(
      recent: [
        FoodHistoryItem(
          food: rice,
          count: 3,
          lastEatenAt: yesterday,
          lastEntry: makeMealEntry(
            id: 'last-rice',
            foodId: 'food-rice',
            name: '米饭',
            grams: 200,
            unitLabel: '碗',
            unitGrams: 100,
            unitAmount: 2,
            calories: 232,
            eatenAt: yesterday,
          ),
        ),
        FoodHistoryItem(
          food: egg,
          count: 1,
          lastEatenAt: twoDaysAgo,
          lastEntry: makeMealEntry(
            id: 'last-egg',
            foodId: 'food-egg',
            name: '鸡蛋',
            grams: 50,
            calories: 70,
            eatenAt: twoDaysAgo,
          ),
        ),
      ],
      frequent: const [],
    );

    await tester.pumpWidget(_app(foods: [rice, egg], history: history));
    await tester.pumpAndSettle();

    // The default filter still lists all search results.
    expect(find.text('米饭'), findsOneWidget);
    expect(find.text('最近'), findsOneWidget);
    expect(find.text('常吃'), findsOneWidget);

    await tester.tap(find.text('最近'));
    await tester.pumpAndSettle();

    expect(find.textContaining('上次 2碗 · 200 g · 昨天'), findsOneWidget);
    expect(find.byTooltip('再记一次 米饭'), findsOneWidget);
    expect(find.byTooltip('再记一次 鸡蛋'), findsOneWidget);
    // Frequent is empty in this fixture.
    await tester.tap(find.text('常吃'));
    await tester.pumpAndSettle();
    expect(find.text('还没有常吃记录'), findsOneWidget);
  });

  testWidgets('history quick-add repeats the last portion snapshot', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 1600));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final rice = makeFood(id: 'food-rice', name: '米饭', portionLabel: '1 碗');
    final lastEntry = makeMealEntry(
      id: 'last-rice',
      foodId: 'food-rice',
      name: '米饭',
      grams: 200,
      unitLabel: '碗',
      unitGrams: 100,
      unitAmount: 2,
      calories: 232,
      proteinG: 5.2,
      fatG: 0.6,
      carbsG: 51.8,
      sodiumMg: 4,
      eatenAt: DateTime(2026, 1, 14, 12),
    );
    final history = FoodHistory(
      recent: [
        FoodHistoryItem(
          food: rice,
          count: 3,
          lastEatenAt: lastEntry.eatenAt,
          lastEntry: lastEntry,
        ),
      ],
      frequent: [
        FoodHistoryItem(
          food: rice,
          count: 3,
          lastEatenAt: lastEntry.eatenAt,
          lastEntry: lastEntry,
        ),
      ],
    );

    await tester.pumpWidget(_app(foods: [rice], history: history, db: db));
    await tester.pumpAndSettle();

    await tester.tap(find.text('常吃'));
    await tester.pumpAndSettle();
    expect(find.textContaining('共 3 次'), findsOneWidget);

    await tester.tap(find.byTooltip('再记一次 米饭'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('已添加 米饭 · 2碗 · 200 g · 232 kcal'),
      findsOneWidget,
    );
    final rows = await db.select(db.mealEntries).get();
    expect(rows, hasLength(1));
    final added = rows.single;
    expect(added.name, '米饭');
    expect(added.mealType, 'breakfast');
    expect(added.foodId, 'food-rice');
    expect(added.grams, 200);
    expect(added.unitLabel, '碗');
    expect(added.unitGrams, 100);
    expect(added.unitAmount, 2);
    expect(added.calories, 232);
    expect(added.proteinG, 5.2);
    expect(added.sodiumMg, 4);
    // Past days use the meal's fixed clock hour (breakfast -> 08:00).
    expect(added.eatenAt, DateTime(2026, 1, 15, 8));

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(await db.select(db.mealEntries).get(), isEmpty);
  });

  testWidgets('quick-add undo snackbar auto-dismisses instead of persisting', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 1600));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final egg = makeFood(
      id: 'food-egg',
      name: '鸡蛋',
      caloriesPer100g: 139,
      defaultPortionGrams: 50,
      portionLabel: '1个',
      unitsJson: '[{"label":"个","grams":50}]',
    );

    await tester.pumpWidget(_app(foods: [egg], db: db));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('快速添加 1个'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.textContaining('已添加 鸡蛋'), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('已添加 鸡蛋'), findsNothing);
  });

  testWidgets('一句话记录 entry opens the describe route for this meal and day', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 1400));
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) =>
              AddFoodScreen(mealType: 'lunch', day: _day),
        ),
        GoRoute(
          path: '/describe',
          builder: (context, state) => Scaffold(
            body: Text(
              'describe:${state.uri.queryParameters['meal']}:'
              '${state.uri.queryParameters['day']}',
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          foodSearchResultsProvider.overrideWith(
            (ref) => Stream.value(const <Food>[]),
          ),
          foodHistoryProvider.overrideWith(
            (ref) => Stream.value(FoodHistory.empty),
          ),
        ],
        child: MaterialApp.router(
          theme: AppTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('一句话记录'), findsOneWidget);
    await tester.tap(find.text('一句话记录'));
    await tester.pumpAndSettle();
    expect(
      find.text('describe:lunch:${_day.toIso8601String()}'),
      findsOneWidget,
    );
  });

  testWidgets('food rows label component-table, estimate and AI sources', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 1800));
    final foods = [
      makeFood(
        id: 'cnf-1',
        name: '鸡胸肉',
        category: '肉蛋',
        source: 'cnf',
        caloriesPer100g: 133,
        defaultPortionGrams: 100,
        portionLabel: '1块',
        unitsJson: '[{"label":"块","grams":100}]',
      ),
      makeFood(
        id: 'est-1',
        name: '黑椒牛柳饭',
        category: '套餐',
        source: 'estimate',
        caloriesPer100g: 170,
        defaultPortionGrams: 350,
        portionLabel: '1份',
      ),
      makeFood(
        id: 'ai-1',
        name: '清蒸鲈鱼',
        category: '菜品',
        source: 'ai',
        caloriesPer100g: 126,
        defaultPortionGrams: 200,
        portionLabel: '1份',
      ),
    ];

    await tester.pumpWidget(_app(foods: foods));
    await tester.pumpAndSettle();

    expect(find.textContaining('每100g 133 kcal · 成分表'), findsOneWidget);
    expect(find.textContaining('每100g 170 kcal · 估算'), findsOneWidget);
    expect(find.textContaining('每100g 126 kcal · AI 估算'), findsOneWidget);

    await tester.tap(find.text('鸡胸肉'));
    await tester.pumpAndSettle();
    expect(find.textContaining('营养来源：中国食物成分表'), findsOneWidget);
    expect(find.textContaining('《中国食物成分表（第6版）》'), findsOneWidget);
  });
}
