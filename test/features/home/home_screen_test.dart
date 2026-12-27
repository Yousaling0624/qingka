import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/utils/nutrition.dart';
import 'package:qingka/core/utils/streak.dart';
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
    const plan = FastingPlan(enabled: true, startHour: 12);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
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
          healthDemoProvider.overrideWithValue(true),
          plannedDeficitProvider.overrideWithValue(0),
          nowProvider.overrideWith((ref) => Stream.value(now)),
          fastingPlanProvider.overrideWithValue(plan),
          fastingStatusProvider.overrideWithValue(plan.status(now)),
          recommendationsProvider.overrideWith(
            (ref) async => const RecommendationResult(),
          ),
          weightLogsProvider.overrideWith(
            (ref) => Stream.value(const <WeightLog>[]),
          ),
          logStreakProvider.overrideWithValue(
            const LogStreak(current: 0, longest: 0, todayLogged: false),
          ),
          daySummariesProvider.overrideWith(
            (ref) async => const <DaySummary>[],
          ),
          dailyCopyProvider.overrideWith(_FallbackCopyNotifier.new),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: HomeScreen(onOpenLog: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Fallback copy is visible immediately and never blocks the page.
    final title = tester.widget<Text>(
      find.byKey(const Key('page-large-title')),
    );
    expect(title.data, '下午好');
    expect(find.text('按自己的节奏记录，今天也在稳步前进。'), findsOneWidget);
    expect(find.byIcon(Icons.auto_awesome_rounded), findsNothing);

    // Energy card with its four macro rings and remaining budget.
    expect(find.text('今日能量'), findsOneWidget);
    expect(find.text('还可吃'), findsOneWidget);
    expect(find.text('热量'), findsOneWidget);
    expect(find.text('蛋白质'), findsOneWidget);
    expect(find.text('碳水'), findsOneWidget);
    expect(find.text('脂肪'), findsOneWidget);
    // The gram rings annotate the daily recommendation after the intake.
    expect(find.text('/120g'), findsOneWidget);
    expect(find.text('/195g'), findsOneWidget);
    expect(find.text('/60g'), findsOneWidget);
    // Calories keep their target in the header instead of the ring.
    expect(find.text('/1800kcal'), findsNothing);

    // Demo health is a single quiet line instead of a banner.
    expect(find.text('演示健康数据 · 在「我的 → 健康数据」接入真实数据'), findsOneWidget);

    // Bento half cards summarise fasting, weight, today and the 7-day window.
    expect(find.text('轻断食'), findsOneWidget);
    expect(find.text('体重'), findsOneWidget);
    expect(find.text('今日记录'), findsOneWidget);
    expect(find.text('近 7 天实际缺口'), findsOneWidget);

    // The next-meal section keeps its swap action and empty guidance.
    expect(find.text('下一餐 · 午餐'), findsOneWidget);
    expect(find.text('换一换'), findsOneWidget);
    expect(find.text('先记一点，才好推荐'), findsOneWidget);

    // The duplicate AI entry card is gone; the camera action remains in the
    // floating navigation. Basal metabolism uses plain Chinese.
    expect(find.text('AI 拍照识别'), findsNothing);
    expect(find.textContaining('基础代谢'), findsOneWidget);
  });

  testWidgets('home renders the next-meal carousel with nested food tiles', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 1, 15, 12, 30);
    const plan = FastingPlan(enabled: true, startHour: 12);
    final recommendation = MealRecommendation(
      title: '鸡胸肉饭',
      reason: '蛋白质充足，脂肪温和，适合训练后的一餐。',
      items: [
        RecommendedItem(
          food: makeFood(name: '鸡胸肉'),
          grams: 120,
          calories: 198,
          proteinG: 37,
          fatG: 4.3,
          carbsG: 0,
          sodiumMg: 60,
        ),
        RecommendedItem(
          food: makeFood(id: 'food-2', name: '糙米饭'),
          grams: 150,
          calories: 170,
          proteinG: 4,
          fatG: 1.2,
          carbsG: 35,
          sodiumMg: 3,
        ),
        RecommendedItem(
          food: makeFood(id: 'food-3', name: '西兰花', category: '蔬菜'),
          grams: 150,
          calories: 51,
          proteinG: 4.2,
          fatG: 0.6,
          carbsG: 10,
          sodiumMg: 50,
        ),
        RecommendedItem(
          food: makeFood(id: 'food-4', name: '橄榄油', category: '油脂'),
          grams: 10,
          calories: 90,
          proteinG: 0,
          fatG: 10,
          carbsG: 0,
          sodiumMg: 0,
        ),
      ],
      calories: 368,
      proteinG: 41,
      fatG: 5.5,
      carbsG: 35,
      sodiumMg: 63,
      tag: '高蛋白',
      fromAi: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          todayEntriesProvider.overrideWith(
            (ref) => Stream.value([makeMealEntry()]),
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
          healthDemoProvider.overrideWithValue(true),
          plannedDeficitProvider.overrideWithValue(0),
          nowProvider.overrideWith((ref) => Stream.value(now)),
          fastingPlanProvider.overrideWithValue(plan),
          fastingStatusProvider.overrideWithValue(plan.status(now)),
          recommendationsProvider.overrideWith(
            (ref) async => RecommendationResult(
              recommendations: [recommendation, recommendation],
              fromAi: true,
            ),
          ),
          weightLogsProvider.overrideWith(
            (ref) => Stream.value([makeWeightLog(weightKg: 74.2)]),
          ),
          daySummariesProvider.overrideWith(
            (ref) async => const <DaySummary>[],
          ),
          dailyCopyProvider.overrideWith(_AiCopyNotifier.new),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: HomeScreen(onOpenLog: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('鸡胸肉'), findsWidgets);
    expect(find.text('糙米饭'), findsWidgets);
    expect(find.text('西兰花'), findsWidgets);
    expect(find.text('橄榄油'), findsWidgets);
    // Every ingredient is laid out; nothing is hidden behind a count hint.
    expect(find.textContaining('种食材'), findsNothing);
    expect(tester.takeException(), isNull);
    expect(find.text('记入午餐'), findsWidgets);
    expect(find.text('其他'), findsWidgets);
    expect(find.text('1/2'), findsNothing);
    expect(find.text('高蛋白'), findsWidgets);
    expect(find.text('AI 推荐'), findsWidgets);
    final title = tester.widget<Text>(
      find.byKey(const Key('page-large-title')),
    );
    expect(title.data, '晚上好，今天也稳稳的');
    expect(find.text('蛋白质还差 38g，晚餐加一份鸡胸或豆腐。'), findsOneWidget);
    expect(find.byIcon(Icons.auto_awesome_rounded), findsOneWidget);
  });

  testWidgets('home shows seven-day average activity instead of today', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 1, 15, 12);
    const plan = FastingPlan(enabled: true, startHour: 12);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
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
              activeCalories: 12,
              steps: 300,
              source: '通知 · 华为运动健康',
              access: HealthAccessState.authorized,
              fromNotification: true,
            ),
          ),
          sevenDayAverageProvider.overrideWith((ref) async => 280),
          healthDemoProvider.overrideWithValue(false),
          plannedDeficitProvider.overrideWithValue(0),
          nowProvider.overrideWith((ref) => Stream.value(now)),
          fastingPlanProvider.overrideWithValue(plan),
          fastingStatusProvider.overrideWithValue(plan.status(now)),
          recommendationsProvider.overrideWith(
            (ref) async => const RecommendationResult(),
          ),
          weightLogsProvider.overrideWith(
            (ref) => Stream.value(const <WeightLog>[]),
          ),
          logStreakProvider.overrideWithValue(
            const LogStreak(current: 0, longest: 0, todayLogged: false),
          ),
          daySummariesProvider.overrideWith(
            (ref) async => const <DaySummary>[],
          ),
          dailyCopyProvider.overrideWith(_FallbackCopyNotifier.new),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: HomeScreen(onOpenLog: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('近7天活动'), findsOneWidget);
    expect(find.text('280'), findsOneWidget);
    expect(find.text('演示健康数据 · 在「我的 → 健康数据」接入真实数据'), findsNothing);
  });

  testWidgets('home fits a 360x640 dark screen at 1.5x text', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final now = DateTime(2026, 1, 15, 12);
    const plan = FastingPlan(enabled: true, startHour: 12);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          todayEntriesProvider.overrideWith(
            (ref) => Stream.value([makeMealEntry()]),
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
          healthDemoProvider.overrideWithValue(true),
          plannedDeficitProvider.overrideWithValue(500),
          nowProvider.overrideWith((ref) => Stream.value(now)),
          fastingPlanProvider.overrideWithValue(plan),
          fastingStatusProvider.overrideWithValue(plan.status(now)),
          recommendationsProvider.overrideWith(
            (ref) async => const RecommendationResult(),
          ),
          weightLogsProvider.overrideWith(
            (ref) => Stream.value([makeWeightLog(weightKg: 74.2)]),
          ),
          logStreakProvider.overrideWithValue(
            const LogStreak(current: 0, longest: 0, todayLogged: false),
          ),
          daySummariesProvider.overrideWith(
            (ref) async => const <DaySummary>[],
          ),
          dailyCopyProvider.overrideWith(_FallbackCopyNotifier.new),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: Scaffold(body: HomeScreen(onOpenLog: () {})),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('今日能量'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('下一餐 · 午餐'), 200);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

class _FallbackCopyNotifier extends DailyCopyNotifier {
  @override
  DailyCopy build() =>
      const DailyCopy(greeting: '下午好', tip: '按自己的节奏记录，今天也在稳步前进。');
}

class _AiCopyNotifier extends DailyCopyNotifier {
  @override
  DailyCopy build() => const DailyCopy(
    greeting: '晚上好，今天也稳稳的',
    tip: '蛋白质还差 38g，晚餐加一份鸡胸或豆腐。',
    fromAi: true,
  );
}
