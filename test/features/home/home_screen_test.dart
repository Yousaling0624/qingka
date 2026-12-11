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
  testWidgets('home shows empty record and recommendation states', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 3000);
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
          theme: AppTheme.dark(),
          home: Scaffold(body: HomeScreen(onOpenLog: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('今日热量缺口'), findsOneWidget);
    expect(find.text('今日记录'), findsOneWidget);
    expect(find.text('还没有记录，先拍一张或手动添加。'), findsOneWidget);
    expect(find.text('先记一点，才好推荐'), findsOneWidget);
    expect(find.text('拍照记录'), findsOneWidget);
    expect(find.text('手动添加'), findsOneWidget);
  });
}
