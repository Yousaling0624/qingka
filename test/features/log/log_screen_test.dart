import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/utils/dates.dart';
import 'package:qingka/core/utils/nutrition.dart';
import 'package:qingka/features/log/log_screen.dart';

import '../../support/fixtures.dart';

final _selectedDay = DateTime(2026, 1, 15);

const _budget = DailyEnergyBudget(
  bmr: 1900,
  activeCalories: 400,
  plannedDeficit: 500,
  intake: 0,
  sex: 'male',
);

class _FixedSelectedDayNotifier extends SelectedDayNotifier {
  _FixedSelectedDayNotifier(this.day);

  final DateTime day;

  @override
  DateTime build() => day;
}

List<Override> _overrides({
  List<MealEntry> entries = const <MealEntry>[],
  List<MealEntry> previousEntries = const <MealEntry>[],
  DailyEnergyBudget? budget = _budget,
  DateTime? selectedDay,
  AppDatabase? db,
}) {
  return [
    selectedDayProvider.overrideWith(
      () => _FixedSelectedDayNotifier(selectedDay ?? _selectedDay),
    ),
    todayEntriesProvider.overrideWith((ref) => Stream.value(entries)),
    previousDayEntriesProvider.overrideWith(
      (ref) => Stream.value(previousEntries),
    ),
    dailyEnergyBudgetProvider.overrideWithValue(budget),
    if (db != null) databaseProvider.overrideWithValue(db),
  ];
}

Widget _app({required List<Override> overrides}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      theme: AppTheme.light(),
      home: const Scaffold(body: LogScreen()),
    ),
  );
}

void _useTallViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('log page shows the week pager, summary and four meal cards', (
    tester,
  ) async {
    _useTallViewport(tester);

    await tester.pumpWidget(_app(overrides: _overrides()));
    await tester.pumpAndSettle();

    // Large page title plus the calendar action stay available.
    expect(find.byKey(const Key('page-large-title')), findsOneWidget);
    expect(find.text('记录'), findsWidgets);
    expect(find.byIcon(Icons.calendar_month_rounded), findsWidgets);
    expect(find.byType(PageView), findsOneWidget);

    expect(find.text('早餐'), findsOneWidget);
    expect(find.text('午餐'), findsOneWidget);
    expect(find.text('晚餐'), findsOneWidget);
    expect(find.text('加餐'), findsOneWidget);

    // Empty meals compress to one quiet 56dp line plus a circular add button.
    expect(find.text('还没记录'), findsNWidgets(4));
    expect(find.text('＋记录'), findsNothing);
    expect(find.byTooltip('添加早餐'), findsOneWidget);
    expect(find.byTooltip('添加午餐'), findsOneWidget);
    expect(find.byTooltip('添加晚餐'), findsOneWidget);
    expect(find.byTooltip('添加加餐'), findsOneWidget);
    expect(find.text('0 kcal'), findsNothing);
    expect(find.text('复制前一天的记录'), findsNothing);
    expect(find.text('点右上角 + 记录这一餐'), findsNothing);
    expect(find.text('拍照记录'), findsNothing);
    expect(find.text('手动添加'), findsNothing);

    // Summary keeps the existing intake / target / remaining data.
    expect(find.text('摄入'), findsOneWidget);
    expect(find.text('目标'), findsOneWidget);
    expect(find.text('剩余'), findsOneWidget);
    // 1900 BMR + 400 active - 500 deficit = 1800; BMR is not a floor.
    expect(find.textContaining('1800'), findsNWidgets(2));
  });

  testWidgets('week pager grows with large text scale without overflow', (
    tester,
  ) async {
    _useTallViewport(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(_app(overrides: _overrides()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(PageView)).height, greaterThan(78));
    expect(find.text('剩余'), findsOneWidget);
    expect(find.text('1800'), findsWidgets);
  });

  testWidgets('past day target keeps that day stored activity', (tester) async {
    _useTallViewport(tester);
    final today = startOfDay(DateTime.now());
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final profile = makeProfile();
    final bmr = NutritionMath.bmr(
      sex: profile.sex,
      weightKg: profile.weightKg,
      heightCm: profile.heightCm,
      age: NutritionMath.ageFromBirthYear(profile.birthYear),
    );
    final expectedTarget = formatNutrient(bmr + 1050 - 550);
    final sample = HealthSample(
      day: yesterday,
      activeCalories: 1050,
      totalCalories: 1050,
      steps: 0,
      source: 'health_connect',
      updatedAt: yesterday,
    );

    await tester.pumpWidget(
      _app(
        overrides: [
          selectedDayProvider.overrideWith(
            () => _FixedSelectedDayNotifier(yesterday),
          ),
          profileProvider.overrideWith((ref) => Stream.value(profile)),
          todayEntriesProvider.overrideWith(
            (ref) => Stream.value([
              makeMealEntry(calories: 2048.5, eatenAt: yesterday),
            ]),
          ),
          previousDayEntriesProvider.overrideWith(
            (ref) => Stream.value(const <MealEntry>[]),
          ),
          todayHealthProvider.overrideWith(
            (ref) async => const HealthSummary(
              activeCalories: 0,
              steps: 0,
              source: 'Health Connect',
            ),
          ),
          sevenDayAverageProvider.overrideWith((ref) async => 300),
          plannedDeficitProvider.overrideWithValue(550),
          selectedDayHealthSampleProvider.overrideWith(
            (ref) => Stream.value(sample),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    // Yesterday's 1050 active kcal stays in its target, so 2048.5 kcal is
    // still within budget instead of being compared with today's 1815.
    expect(find.text(expectedTarget), findsOneWidget);
    expect(find.text('剩余'), findsOneWidget);
    expect(find.text('超出'), findsNothing);
  });

  testWidgets('log summary shows 暂无 when no budget is available', (
    tester,
  ) async {
    _useTallViewport(tester);

    await tester.pumpWidget(_app(overrides: _overrides(budget: null)));
    await tester.pumpAndSettle();

    expect(find.text('暂无'), findsNWidgets(2));
  });

  testWidgets('log summary applies the absolute floor to the intake budget', (
    tester,
  ) async {
    _useTallViewport(tester);

    await tester.pumpWidget(
      _app(
        overrides: _overrides(
          entries: [
            makeMealEntry(calories: 1456, proteinG: 68, fatG: 62, carbsG: 163),
          ],
          budget: const DailyEnergyBudget(
            bmr: 2049,
            activeCalories: 0,
            plannedDeficit: 549,
            intake: 1456,
            sex: 'male',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 2049 BMR - 549 planned deficit = 1500 kcal, the male absolute floor;
    // 1500 - 1456 = 44. Intake is allowed to sit below BMR.
    expect(find.text('1500'), findsOneWidget);
    expect(find.text('44'), findsOneWidget);
    expect(find.text('2049'), findsNothing);
  });

  testWidgets('header arrows step one day forward and back', (tester) async {
    _useTallViewport(tester);

    await tester.pumpWidget(_app(overrides: _overrides()));
    await tester.pumpAndSettle();

    final todayLabel = formatDateCn(_selectedDay);
    final tomorrowLabel = formatDateCn(
      _selectedDay.add(const Duration(days: 1)),
    );
    expect(find.text(todayLabel), findsOneWidget);

    await tester.tap(find.byTooltip('后一天'));
    await tester.pumpAndSettle();

    expect(find.text(todayLabel), findsNothing);
    expect(find.text(tomorrowLabel), findsOneWidget);

    await tester.tap(find.byTooltip('前一天'));
    await tester.pumpAndSettle();

    expect(find.text(todayLabel), findsOneWidget);
    expect(find.text(tomorrowLabel), findsNothing);
  });

  testWidgets('horizontal flick on a food row does not change the day', (
    tester,
  ) async {
    _useTallViewport(tester);

    await tester.pumpWidget(
      _app(overrides: _overrides(entries: [makeMealEntry()])),
    );
    await tester.pumpAndSettle();

    final dayLabel = formatDateCn(_selectedDay);
    expect(find.text(dayLabel), findsOneWidget);

    // Short and slower than Dismissible's dismiss threshold/velocity, so the
    // row snaps back without deleting. If the page-level day flick won the
    // gesture arena, the selected day (and subtitle) would change instead.
    await tester.fling(find.text('米饭'), const Offset(-60, 0), 500);
    await tester.pumpAndSettle();

    expect(find.text(dayLabel), findsOneWidget);
    expect(find.text('米饭'), findsOneWidget);
  });

  testWidgets('tapping the breakfast add button opens add-food for that meal', (
    tester,
  ) async {
    _useTallViewport(tester);

    String? meal;
    String? day;
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: LogScreen()),
        ),
        GoRoute(
          path: '/add-food',
          builder: (context, state) {
            meal = state.uri.queryParameters['meal'];
            day = state.uri.queryParameters['day'];
            return const Scaffold(body: Center(child: Text('添加食物')));
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(),
        child: MaterialApp.router(
          theme: AppTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('添加早餐'));
    await tester.pumpAndSettle();

    expect(find.text('添加食物'), findsOneWidget);
    expect(meal, 'breakfast');
    expect(day, isNotNull);
    expect(DateTime.tryParse(day!), isNotNull);
  });

  testWidgets('food row long-press opens edit and delete actions', (
    tester,
  ) async {
    _useTallViewport(tester);

    await tester.pumpWidget(
      _app(overrides: _overrides(entries: [makeMealEntry()])),
    );
    await tester.pumpAndSettle();

    expect(find.text('米饭'), findsOneWidget);
    expect(find.text('174 kcal'), findsNWidgets(2));

    await tester.longPress(find.text('米饭'));
    await tester.pumpAndSettle();

    expect(find.text('编辑'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    // The edit action reuses the existing portion sheet.
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();

    expect(find.text('修改记录'), findsOneWidget);
  });

  testWidgets('edit sheet keeps exact values and supports manual nutrition', (
    tester,
  ) async {
    _useTallViewport(tester);

    await tester.pumpWidget(
      _app(
        overrides: _overrides(
          entries: [
            makeMealEntry(
              foodId: null,
              grams: 150,
              unitLabel: '个',
              unitGrams: 50,
              unitAmount: 3,
              calories: 174.56,
              proteinG: 3.94,
              fatG: 0.45,
              carbsG: 38.85,
              sodiumMg: 3.2,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('米饭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();

    expect(find.text('修改记录'), findsOneWidget);
    expect(_field(tester, '份量').controller!.text, '3');
    expect(_field(tester, '热量').controller!.text, '174.56');
    expect(_field(tester, '蛋白质').controller!.text, '3.94');
    expect(_field(tester, '脂肪').controller!.text, '0.45');
    expect(_field(tester, '碳水').controller!.text, '38.85');
    expect(_field(tester, '钠').controller!.text, '3.2');

    // Unit changes preserve the physical portion; grams mode shows 150 g.
    await tester.tap(find.text('克'));
    await tester.pump();
    expect(_field(tester, '份量').controller!.text, '150');
    await tester.tap(find.text('个'));
    await tester.pump();
    expect(_field(tester, '份量').controller!.text, '3');

    // Changing the portion recalculates with four decimals, not rounded ones.
    final amount = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '份量',
    );
    await tester.enterText(amount, '2');
    await tester.pump();
    expect(_field(tester, '热量').controller!.text, '116.3733');
    expect(_field(tester, '蛋白质').controller!.text, '2.6267');

    // A manual nutrition edit is kept when the portion changes again.
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == '热量',
      ),
      '999',
    );
    await tester.pump();
    expect(find.text('按份量重算'), findsOneWidget);
    await tester.tap(find.text('克'));
    await tester.pump();
    await tester.enterText(amount, '300');
    await tester.pump();
    expect(_field(tester, '热量').controller!.text, '999');

    // Explicit recalculation uses the original per-gram baseline.
    await tester.tap(find.text('按份量重算'));
    await tester.pump();
    expect(_field(tester, '热量').controller!.text, '349.12');
    expect(_field(tester, '蛋白质').controller!.text, '7.88');
  });

  testWidgets('quick log bar opens each capture flow for the selected day', (
    tester,
  ) async {
    _useTallViewport(tester);

    final visits = <(String, String?, String?)>[];
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: LogScreen()),
        ),
        for (final path in ['/photo', '/describe', '/scan', '/add-food'])
          GoRoute(
            path: path,
            builder: (context, state) {
              visits.add((
                state.uri.path,
                state.uri.queryParameters['meal'],
                state.uri.queryParameters['day'],
              ));
              return const Scaffold(body: Center(child: Text('快捷入口')));
            },
          ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(),
        child: MaterialApp.router(
          theme: AppTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final label in ['拍照', '一句话', '扫码', '搜索']) {
      expect(find.text(label), findsOneWidget);
    }

    Future<void> open(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text('快捷入口'), findsOneWidget);
      router.go('/');
      await tester.pumpAndSettle();
    }

    await open('拍照');
    await open('一句话');
    await open('扫码');
    await open('搜索');

    expect(visits.map((visit) => visit.$1).toList(), [
      '/photo',
      '/describe',
      '/scan',
      '/add-food',
    ]);
    for (final visit in visits) {
      expect(visit.$2, isNotNull);
      expect(visit.$3, isNotNull);
      expect(
        isSameDay(DateTime.parse(Uri.decodeComponent(visit.$3!)), _selectedDay),
        isTrue,
      );
    }
    // Camera quick entry requests the camera source explicitly.
    expect(visits.first.$1, '/photo');
  });

  testWidgets('log page fits a 360x640 dark screen at 1.5x text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(entries: [makeMealEntry()]),
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: const Scaffold(body: LogScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.text('加餐'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('加餐'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('copy card duplicates the previous day with preserved times', (
    tester,
  ) async {
    _useTallViewport(tester);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final previous = [
      makeMealEntry(
        id: 'prev-breakfast',
        mealType: 'breakfast',
        name: '鸡蛋',
        grams: 100,
        unitLabel: '个',
        unitGrams: 50,
        unitAmount: 2,
        calories: 174,
        eatenAt: DateTime(2026, 1, 14, 8, 15),
      ),
      makeMealEntry(
        id: 'prev-lunch',
        mealType: 'lunch',
        name: '米饭',
        calories: 176,
        eatenAt: DateTime(2026, 1, 14, 12, 30),
      ),
    ];

    await tester.pumpWidget(
      _app(
        overrides: _overrides(previousEntries: previous, db: db),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('复制前一天的记录'), findsOneWidget);
    expect(find.textContaining('1月14日 周三 · 2 条 · 350 kcal'), findsOneWidget);

    await tester.tap(find.text('复制前一天的记录'));
    await tester.pumpAndSettle();

    expect(find.text('已复制前一天的 2 条记录'), findsOneWidget);
    final copied = await db.select(db.mealEntries).get();
    expect(copied, hasLength(2));
    final breakfast = copied.firstWhere((e) => e.mealType == 'breakfast');
    expect(breakfast.name, '鸡蛋');
    expect(breakfast.eatenAt, DateTime(2026, 1, 15, 8, 15));
    expect(breakfast.unitLabel, '个');
    expect(breakfast.unitAmount, 2);
    expect(breakfast.calories, 174);
    final lunch = copied.firstWhere((e) => e.mealType == 'lunch');
    expect(lunch.eatenAt, DateTime(2026, 1, 15, 12, 30));
    expect(lunch.foodId, 'food-1');

    // Undo removes every copied row again.
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(await db.select(db.mealEntries).get(), isEmpty);
  });

  testWidgets('entry action sheet offers 再记一次 and copies to today', (
    tester,
  ) async {
    _useTallViewport(tester);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final entry = makeMealEntry(
      id: 'old-entry',
      foodId: null,
      name: '自制沙拉',
      mealType: 'dinner',
      grams: 220,
      unitLabel: '份',
      unitGrams: 110,
      unitAmount: 2,
      calories: 320,
      proteinG: 18,
      fatG: 12,
      carbsG: 35,
      sodiumMg: 410,
    );

    await tester.pumpWidget(
      _app(
        overrides: _overrides(entries: [entry], db: db),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('自制沙拉'));
    await tester.pumpAndSettle();

    expect(find.text('再记一次'), findsOneWidget);
    expect(find.text('按同样份量记到今天'), findsOneWidget);

    await tester.tap(find.text('再记一次'));
    await tester.pumpAndSettle();

    expect(find.text('已记到今天 · 自制沙拉'), findsOneWidget);
    final inserted = await db.select(db.mealEntries).get();
    expect(inserted, hasLength(1));
    final copy = inserted.single;
    expect(copy.id, isNot('old-entry'));
    expect(copy.name, '自制沙拉');
    expect(copy.mealType, 'dinner');
    expect(copy.grams, 220);
    expect(copy.unitLabel, '份');
    expect(copy.unitGrams, 110);
    expect(copy.unitAmount, 2);
    expect(copy.calories, 320);
    expect(copy.proteinG, 18);
    expect(copy.sodiumMg, 410);
    final now = DateTime.now();
    expect(isSameDay(copy.eatenAt, now), isTrue);
  });
}

TextField _field(WidgetTester tester, String label) {
  return tester
      .widgetList<TextField>(find.byType(TextField))
      .firstWhere((field) => field.decoration?.labelText == label);
}
