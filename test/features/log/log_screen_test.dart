import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:qingka/core/db/app_database.dart';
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
  DailyEnergyBudget? budget = _budget,
  DateTime? selectedDay,
}) {
  return [
    selectedDayProvider.overrideWith(
      () => _FixedSelectedDayNotifier(selectedDay ?? _selectedDay),
    ),
    todayEntriesProvider.overrideWith((ref) => Stream.value(entries)),
    dailyEnergyBudgetProvider.overrideWithValue(budget),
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
    expect(find.text('点右上角 + 记录这一餐'), findsNothing);
    expect(find.text('拍照记录'), findsNothing);
    expect(find.text('手动添加'), findsNothing);

    // Summary keeps the existing intake / target / remaining data.
    expect(find.text('摄入'), findsOneWidget);
    expect(find.text('目标'), findsOneWidget);
    expect(find.text('剩余'), findsOneWidget);
    // 1900 BMR + 400 active - 500 deficit would be 1800, but the BMR floor
    // keeps the budget at 1900.
    expect(find.textContaining('1900'), findsNWidgets(2));
  });

  testWidgets('log summary shows 暂无 when no budget is available', (
    tester,
  ) async {
    _useTallViewport(tester);

    await tester.pumpWidget(_app(overrides: _overrides(budget: null)));
    await tester.pumpAndSettle();

    expect(find.text('暂无'), findsNWidgets(2));
  });

  testWidgets('log summary applies the BMR floor to the intake budget', (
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

    // 2049 BMR - 549 planned deficit = 1500 kcal, which is below BMR, so the
    // budget stays at 2049; 2049 - 1456 = 593.
    expect(find.text('2049'), findsOneWidget);
    expect(find.text('593'), findsOneWidget);
    expect(find.text('1500'), findsNothing);
  });

  testWidgets('horizontal flick over meal cards moves one day forward', (
    tester,
  ) async {
    _useTallViewport(tester);

    await tester.pumpWidget(_app(overrides: _overrides()));
    await tester.pumpAndSettle();

    final todayLabel = formatDateCn(_selectedDay);
    final tomorrowLabel = formatDateCn(
      _selectedDay.add(const Duration(days: 1)),
    );
    expect(find.text(todayLabel), findsOneWidget);

    await tester.fling(find.text('早餐'), const Offset(-320, 0), 1200);
    await tester.pumpAndSettle();

    expect(find.text(todayLabel), findsNothing);
    expect(find.text(tomorrowLabel), findsOneWidget);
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

    expect(find.text('修改份量'), findsOneWidget);
  });
}
