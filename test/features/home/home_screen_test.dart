import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/utils/nutrition.dart';
import 'package:qingka/features/home/home_screen.dart';

import '../../support/fixtures.dart';

void main() {
  testWidgets('home shows the calorie ring and friendly empty states', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 1, 15, 12);
    const plan = FastingPlan(
      enabled: true,
      startHour: 12,
      endHour: 20,
      protocol: '16:8',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          todayEntriesProvider.overrideWith(
            (ref) => Stream.value(const <MealEntry>[]),
          ),
          macroTargetsProvider.overrideWith(
            (ref) => const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
          todayHealthProvider.overrideWith(
            (ref) async => const HealthSummary(
              activeCalories: 300,
              steps: 5000,
              source: '演示数据',
            ),
          ),
          sevenDayAverageProvider.overrideWith((ref) async => 300),
          nowProvider.overrideWith((ref) => Stream.value(now)),
          fastingPlanProvider.overrideWithValue(plan),
          fastingStatusProvider.overrideWithValue(plan.status(now)),
          recommendationsProvider.overrideWith(
            (ref) async => const <MealRecommendation>[],
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: HomeScreen(onOpenLog: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Ring card and macro card.
    expect(find.text('今日热量'), findsOneWidget);
    expect(find.text('还可吃'), findsOneWidget);
    expect(find.text('营养目标'), findsOneWidget);
    expect(find.text('蛋白质'), findsOneWidget);
    expect(find.text('碳水'), findsOneWidget);
    expect(find.text('脂肪'), findsOneWidget);

    // Demo health is shown exactly once on the page.
    expect(find.text('演示数据 · 健康消耗为模拟值'), findsOneWidget);

    // Empty guidance replaces four empty meal rows.
    expect(find.text('拍一张，开始今天的记录'), findsOneWidget);
    expect(find.text('先记一点，才好推荐'), findsOneWidget);
    expect(find.text('拍照记录'), findsOneWidget);
    expect(find.text('手动添加'), findsNothing);

    // The next-meal section keeps its swap action.
    expect(find.text('下一餐 · 午餐'), findsOneWidget);
    expect(find.text('换一换'), findsOneWidget);
  });
}
