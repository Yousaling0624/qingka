import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/log/custom_food_list_screen.dart';

Future<void> _insertFood(
  AppDatabase db, {
  required String id,
  required String name,
  String source = 'custom',
  bool isCustom = true,
  double calories = 180,
  String portionLabel = '1 盘',
}) {
  return db.addCustomFood(
    FoodsCompanion.insert(
      id: id,
      name: name,
      category: '菜品',
      caloriesPer100g: calories,
      proteinPer100g: 10,
      fatPer100g: 8,
      carbsPer100g: 12,
      sodiumPer100g: 300,
      defaultPortionGrams: const Value(200),
      portionLabel: Value(portionLabel),
      source: Value(source),
      isCustom: Value(isCustom),
    ),
  );
}

void main() {
  late AppDatabase db;
  Food? openedWith;
  bool openedNew = false;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    openedWith = null;
    openedNew = false;
  });

  tearDown(() async {
    await db.close();
  });

  Widget app() {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const CustomFoodListScreen(),
        ),
        GoRoute(
          path: '/food/new',
          builder: (context, state) {
            final extra = state.extra;
            if (extra is Food) {
              openedWith = extra;
            } else {
              openedNew = true;
            }
            return const Scaffold(body: Center(child: Text('食物表单')));
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    return ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        // Query once per invalidation instead of using a Drift watch stream so
        // the widget test does not leave a stream-cancel timer pending.
        manageableFoodsProvider.overrideWith((ref) async* {
          final foods = await db.getAllFoods();
          yield foods
              .where(
                (food) =>
                    food.isCustom ||
                    food.source == 'custom' ||
                    food.source == 'ai',
              )
              .toList(growable: false);
        }),
      ],
      child: MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
    );
  }

  testWidgets('empty state offers to create a custom food', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('我的食物'), findsOneWidget);
    expect(find.text('自定义食物与 AI 识别菜品'), findsOneWidget);
    expect(find.text('还没有自定义食物'), findsOneWidget);
    expect(find.text('新建自定义食物'), findsOneWidget);

    await tester.tap(find.text('新建自定义食物'));
    await tester.pumpAndSettle();
    expect(find.text('食物表单'), findsOneWidget);
    expect(openedNew, isTrue);
  });

  testWidgets(
    'lists custom and AI foods, opens edit and supports delete undo',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _insertFood(db, id: 'custom-1', name: '番茄炒蛋', calories: 180);
      await _insertFood(
        db,
        id: 'ai-1',
        name: '清蒸鲈鱼',
        source: 'ai',
        isCustom: false,
        calories: 126,
        portionLabel: '1 份',
      );

      await tester.pumpWidget(app());
      await tester.pumpAndSettle();

      expect(find.text('共 2 个'), findsOneWidget);
      expect(find.text('番茄炒蛋'), findsOneWidget);
      expect(find.text('清蒸鲈鱼'), findsOneWidget);
      expect(
        find.textContaining('菜品 · 180 kcal/100g · 默认 1 盘 · 自定义'),
        findsOneWidget,
      );
      expect(
        find.textContaining('菜品 · 126 kcal/100g · 默认 1 份 · AI 估算'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.restaurant_rounded), findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome_rounded), findsOneWidget);

      await tester.tap(find.text('番茄炒蛋'));
      await tester.pumpAndSettle();
      expect(find.text('食物表单'), findsOneWidget);
      expect(openedWith?.id, 'custom-1');
      expect(openedWith?.name, '番茄炒蛋');

      // Navigate back to the list.
      final router = GoRouter.of(tester.element(find.text('食物表单')));
      router.pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('删除 番茄炒蛋'));
      await tester.pumpAndSettle();
      expect(find.text('删除「番茄炒蛋」？'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await tester.pumpAndSettle();

      expect(find.text('番茄炒蛋'), findsNothing);
      expect(find.text('已删除 番茄炒蛋'), findsOneWidget);
      expect(await db.getFoodById('custom-1'), isNull);
      expect(find.text('清蒸鲈鱼'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(find.text('番茄炒蛋'), findsOneWidget);
      expect((await db.getFoodById('custom-1'))?.name, '番茄炒蛋');
    },
  );
}
