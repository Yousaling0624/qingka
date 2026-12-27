import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/utils/dates.dart';
import 'package:qingka/core/utils/milestones.dart';
import 'package:qingka/core/utils/nutrition.dart';
import 'package:qingka/core/utils/streak.dart';
import 'package:qingka/features/trends/trends_screen.dart';

import '../../support/fixtures.dart';

void main() {
  testWidgets('trends switches ranges without empty placeholders flickering', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final day = startOfDay(DateTime.now());
    final summaries = [
      for (var i = 29; i >= 0; i--)
        DaySummary(
          day: day.subtract(Duration(days: i)),
          intake: i < 7 ? 1800 : 1200,
          burn: i < 7 ? 2500 : 1700,
          deficit: i < 7 ? 700 : 500,
          activeCalories: 300,
        ),
    ];
    final weights = [
      WeightLog(
        id: 'weight-1',
        weightKg: 75.2,
        loggedAt: day.subtract(const Duration(days: 6)),
        note: '',
        createdAt: day,
      ),
      WeightLog(
        id: 'weight-2',
        weightKg: 74.6,
        loggedAt: day.subtract(const Duration(days: 2)),
        note: '',
        createdAt: day,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          daySummariesProvider.overrideWith((ref) async => summaries),
          weightLogsProvider.overrideWith((ref) => Stream.value(weights)),
          weightGoalProgressProvider.overrideWithValue(
            const WeightGoalProgress(),
          ),
          logStreakProvider.overrideWithValue(
            const LogStreak(current: 0, longest: 0, todayLogged: false),
          ),
          plannedDeficitProvider.overrideWithValue(500),
          macroTargetsProvider.overrideWith(
            (ref) => const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TrendsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final title = tester.widget<Text>(
      find.byKey(const Key('page-large-title')),
    );
    expect(title.data, '趋势');
    expect(find.text('7 天'), findsOneWidget);
    expect(find.text('14 天'), findsOneWidget);
    expect(find.text('30 天'), findsOneWidget);
    expect(find.text('近 14 天 · 实际缺口 = 消耗 − 摄入'), findsOneWidget);
    expect(find.text('平均摄入'), findsOneWidget);
    expect(find.text('平均实际缺口'), findsOneWidget);
    expect(find.text('体重趋势'), findsOneWidget);
    expect(find.text('每日热量缺口'), findsOneWidget);
    expect(find.text('1500'), findsOneWidget);
    expect(find.text('600'), findsOneWidget);
    expect(find.text('—'), findsNothing);
    expect(find.text('AI 建议'), findsOneWidget);
    expect(find.text('鼓励'), findsOneWidget);
    expect(find.text('观察'), findsOneWidget);
    expect(find.text('调整建议'), findsOneWidget);
    expect(find.text('本地建议'), findsOneWidget);
    expect(find.text('去调整计划'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('每日热量缺口')).dy,
      lessThan(tester.getTopLeft(find.text('体重趋势')).dy),
    );
    expect(
      tester.getTopLeft(find.text('体重趋势')).dy,
      lessThan(tester.getTopLeft(find.text('AI 建议')).dy),
    );

    await tester.tap(find.text('7 天'));
    await tester.pump();
    expect(find.text('近 7 天 · 实际缺口 = 消耗 − 摄入'), findsOneWidget);
    expect(find.text('1800'), findsOneWidget);
    // 700 appears in both the average card and the weekly summary.
    expect(find.text('700'), findsNWidgets(2));
    expect(find.text('—'), findsNothing);
    await tester.pumpAndSettle();

    await tester.tap(find.text('30 天'));
    await tester.pump();
    expect(find.text('近 30 天 · 实际缺口 = 消耗 − 摄入'), findsOneWidget);
    expect(find.text('1340'), findsOneWidget);
    expect(find.text('547'), findsOneWidget);
    expect(find.text('—'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('trends shows the weight empty hint and record pill', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          daySummariesProvider.overrideWith(
            (ref) async => const <DaySummary>[],
          ),
          weightLogsProvider.overrideWith(
            (ref) => Stream.value(const <WeightLog>[]),
          ),
          weightGoalProgressProvider.overrideWithValue(
            const WeightGoalProgress(),
          ),
          logStreakProvider.overrideWithValue(
            const LogStreak(current: 0, longest: 0, todayLogged: false),
          ),
          plannedDeficitProvider.overrideWithValue(0),
          macroTargetsProvider.overrideWith(
            (ref) => const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TrendsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('还没有体重记录'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '记录体重'), findsOneWidget);
    expect(find.text('每日热量缺口'), findsOneWidget);
    expect(find.text('记录饮食后这里会出现柱子'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(2));
  });

  testWidgets('trends asks for more days instead of forcing conclusions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final day = startOfDay(DateTime.now());
    final summaries = [
      DaySummary(
        day: day,
        intake: 1800,
        burn: 2500,
        deficit: 700,
        activeCalories: 300,
        proteinG: 90,
        fatG: 60,
        carbsG: 200,
        entryCount: 3,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          daySummariesProvider.overrideWith((ref) async => summaries),
          weightLogsProvider.overrideWith(
            (ref) => Stream.value(const <WeightLog>[]),
          ),
          weightGoalProgressProvider.overrideWithValue(
            const WeightGoalProgress(),
          ),
          logStreakProvider.overrideWithValue(
            const LogStreak(current: 0, longest: 0, todayLogged: false),
          ),
          plannedDeficitProvider.overrideWithValue(500),
          macroTargetsProvider.overrideWith(
            (ref) => const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TrendsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('再记录几天，就能给你更准的建议。'), findsOneWidget);
    expect(find.text('已经留下 1 天记录，先把这份关注保持住。'), findsOneWidget);
    expect(find.text('明天尽量记录每一餐，连续 3 天后这里会出现趋势分析。'), findsOneWidget);
    expect(find.text('AI 生成'), findsNothing);
    expect(find.text('本地建议'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.refresh_rounded));
    await tester.pumpAndSettle();
    expect(find.text('再记录几天，就能给你更准的建议。'), findsOneWidget);
    expect(find.text('AI 建议暂时不可用，已显示本地建议'), findsNothing);
    expect(find.text('AI 未配置，当前显示本地建议'), findsNothing);
  });

  testWidgets('weight card shows projected goal date for a steady trend', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final day = startOfDay(DateTime.now());
    final weights = [
      for (var i = 0; i < 3; i++)
        WeightLog(
          id: 'w$i',
          weightKg: 78.0 - i * 1.0,
          loggedAt: day.subtract(Duration(days: 13 - i * 6)),
          note: '',
          createdAt: day,
        ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          daySummariesProvider.overrideWith(
            (ref) async => const <DaySummary>[],
          ),
          weightLogsProvider.overrideWith((ref) => Stream.value(weights)),
          weightGoalProgressProvider.overrideWithValue(
            const WeightGoalProgress(),
          ),
          logStreakProvider.overrideWithValue(
            const LogStreak(current: 0, longest: 0, todayLogged: false),
          ),
          plannedDeficitProvider.overrideWithValue(500),
          macroTargetsProvider.overrideWith(
            (ref) => const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TrendsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('kg/周'), findsOneWidget);
    expect(find.textContaining('预计'), findsOneWidget);
    expect(find.textContaining('达到目标'), findsOneWidget);
  });

  testWidgets('weight card flags a trend moving away from the goal', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final day = startOfDay(DateTime.now());
    final weights = [
      for (var i = 0; i < 3; i++)
        WeightLog(
          id: 'w$i',
          weightKg: 70.0 + i * 1.0,
          loggedAt: day.subtract(Duration(days: 13 - i * 6)),
          note: '',
          createdAt: day,
        ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          daySummariesProvider.overrideWith(
            (ref) async => const <DaySummary>[],
          ),
          weightLogsProvider.overrideWith((ref) => Stream.value(weights)),
          weightGoalProgressProvider.overrideWithValue(
            const WeightGoalProgress(),
          ),
          logStreakProvider.overrideWithValue(
            const LogStreak(current: 0, longest: 0, todayLogged: false),
          ),
          plannedDeficitProvider.overrideWithValue(500),
          macroTargetsProvider.overrideWith(
            (ref) => const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TrendsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('+'), findsWidgets);
    expect(find.textContaining('与目标方向相反'), findsOneWidget);
  });

  testWidgets('weight card reports achieved goal within tolerance', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final day = startOfDay(DateTime.now());
    final weights = [
      WeightLog(
        id: 'w0',
        weightKg: 65.1,
        loggedAt: day.subtract(const Duration(days: 1)),
        note: '',
        createdAt: day,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          daySummariesProvider.overrideWith(
            (ref) async => const <DaySummary>[],
          ),
          weightLogsProvider.overrideWith((ref) => Stream.value(weights)),
          weightGoalProgressProvider.overrideWithValue(
            const WeightGoalProgress(),
          ),
          logStreakProvider.overrideWithValue(
            const LogStreak(current: 0, longest: 0, todayLogged: false),
          ),
          plannedDeficitProvider.overrideWithValue(500),
          macroTargetsProvider.overrideWith(
            (ref) => const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TrendsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('已达到目标体重'), findsOneWidget);
  });

  testWidgets('period report summarises the week and switches to month', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final today = startOfDay(DateTime.now());
    final summaries = [
      DaySummary(
        day: today,
        intake: 1400,
        burn: 2200,
        deficit: 800,
        activeCalories: 300,
        proteinG: 130,
        fatG: 50,
        carbsG: 150,
        entryCount: 2,
        caloriesByMeal: const {'lunch': 500, 'dinner': 900},
      ),
    ];
    final weights = [
      WeightLog(
        id: 'w0',
        weightKg: 70.0,
        loggedAt: today.subtract(const Duration(days: 2)),
        note: '',
        createdAt: today,
      ),
      WeightLog(
        id: 'w1',
        weightKg: 69.4,
        loggedAt: today,
        note: '',
        createdAt: today,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          daySummariesProvider.overrideWith((ref) async => summaries),
          weightLogsProvider.overrideWith((ref) => Stream.value(weights)),
          weightGoalProgressProvider.overrideWithValue(
            const WeightGoalProgress(),
          ),
          logStreakProvider.overrideWithValue(
            const LogStreak(current: 0, longest: 0, todayLogged: false),
          ),
          plannedDeficitProvider.overrideWithValue(500),
          macroTargetsProvider.overrideWith(
            (ref) => const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TrendsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('周期总结'), findsOneWidget);
    expect(find.text('周报'), findsOneWidget);
    expect(find.text('月报'), findsOneWidget);
    expect(find.text('平均缺口'), findsOneWidget);
    expect(find.text('体重变化'), findsOneWidget);
    expect(find.text('蛋白质达标'), findsOneWidget);
    expect(find.text('最容易超标的一餐'), findsOneWidget);
    expect(find.text('-0.6'), findsOneWidget);
    expect(find.text('晚餐'), findsOneWidget);
    expect(find.textContaining('蛋白质达标 1/1 天'), findsOneWidget);
    expect(find.textContaining('晚餐最容易超标（1 天）'), findsOneWidget);
    expect(find.text('下阶段建议'), findsOneWidget);
    expect(find.textContaining('本周还只记录了 1 天'), findsOneWidget);
    expect(find.textContaining('平均多 360 kcal'), findsOneWidget);

    await tester.tap(find.text('月报'));
    await tester.pumpAndSettle();

    expect(find.textContaining('月报 ·'), findsOneWidget);
    expect(find.textContaining('本月还只记录了 1 天'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('milestone card shows achieved nodes and streak summary', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final day = startOfDay(DateTime.now());
    final weights = [
      WeightLog(
        id: 'w0',
        weightKg: 80,
        loggedAt: DateTime(day.year, day.month, day.day - 4),
        note: '',
        createdAt: day,
      ),
      WeightLog(
        id: 'w1',
        weightKg: 77,
        loggedAt: DateTime(day.year, day.month, day.day - 2),
        note: '',
        createdAt: day,
      ),
      WeightLog(
        id: 'w2',
        weightKg: 75,
        loggedAt: day,
        note: '',
        createdAt: day,
      ),
    ];
    final progress = buildWeightGoalProgress(
      logs: weights,
      goalWeightKg: 70,
      now: DateTime(day.year, day.month, day.day, 23),
    );
    final activeDays = {
      day,
      DateTime(day.year, day.month, day.day - 1),
      DateTime(day.year, day.month, day.day - 2),
      DateTime(day.year, day.month, day.day - 6),
    };

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          daySummariesProvider.overrideWith(
            (ref) async => const <DaySummary>[],
          ),
          weightLogsProvider.overrideWith((ref) => Stream.value(weights)),
          weightGoalProgressProvider.overrideWithValue(progress),
          logStreakProvider.overrideWithValue(
            LogStreak(
              current: 3,
              longest: 4,
              todayLogged: true,
              activeDays: activeDays,
            ),
          ),
          plannedDeficitProvider.overrideWithValue(500),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TrendsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('目标进度'), findsOneWidget);
    expect(find.text('50%'), findsNWidgets(2)); // header + node label
    expect(find.text('距目标还差 5.0 kg · 已解锁 2/4 个节点'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(find.text('75%'), findsOneWidget);
    expect(find.text('目标'), findsOneWidget);
    expect(find.text(formatShortDate(day)), findsWidgets);

    expect(find.text('连续记录'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('天'), findsOneWidget);
    expect(find.text('最长连续 4 天 · 记录饮食或体重都算一天'), findsOneWidget);
    expect(find.text('今'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(6));
  });

  testWidgets('milestone cards fit a 360x640 dark screen at 1.5x text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final day = startOfDay(DateTime.now());
    final weights = [
      WeightLog(
        id: 'w0',
        weightKg: 80,
        loggedAt: DateTime(day.year, day.month, day.day - 2),
        note: '',
        createdAt: day,
      ),
      WeightLog(
        id: 'w1',
        weightKg: 72.4,
        loggedAt: day,
        note: '',
        createdAt: day,
      ),
    ];
    final progress = buildWeightGoalProgress(
      logs: weights,
      goalWeightKg: 70,
      now: DateTime(day.year, day.month, day.day, 23),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          daySummariesProvider.overrideWith(
            (ref) async => const <DaySummary>[],
          ),
          weightLogsProvider.overrideWith((ref) => Stream.value(weights)),
          weightGoalProgressProvider.overrideWithValue(progress),
          logStreakProvider.overrideWithValue(
            LogStreak(
              current: 12,
              longest: 30,
              todayLogged: true,
              activeDays: {day},
            ),
          ),
          plannedDeficitProvider.overrideWithValue(500),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: const Scaffold(body: TrendsScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('目标进度'), 200);
    await tester.pumpAndSettle();
    expect(find.text('目标进度'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('连续记录'), 200);
    await tester.pumpAndSettle();
    expect(find.text('连续记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
