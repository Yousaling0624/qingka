import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/weight_plan_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/settings/new_plan_screen.dart';
import 'package:qingka/features/settings/plans_screen.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> seed({required DateTime now, bool withHistory = true}) async {
    await db.saveProfile(
      ProfilesCompanion.insert(
        sex: 'male',
        birthYear: 1996,
        heightCm: 175,
        weightKg: 75,
        goalWeightKg: 65,
        activityLevel: 'moderate',
        weeklyRateKg: -0.5,
        onboardingDone: const Value(true),
      ),
    );
    await db.addTarget(
      TargetsCompanion.insert(
        calories: 1600,
        proteinG: 120,
        fatG: 60,
        carbsG: 195,
        sodiumMg: 2000,
      ),
    );
    final service = WeightPlanService(db);
    if (withHistory) {
      await service.createPlan(
        name: '第一阶段',
        startWeightKg: 75,
        goalWeightKg: 70,
        weeklyRateKg: -0.5,
        activityLevel: 'moderate',
        startAt: DateTime(2026, 1, 1),
      );
    }
    await service.createPlan(
      name: '第二阶段',
      startWeightKg: 72,
      goalWeightKg: 65,
      weeklyRateKg: -0.5,
      activityLevel: 'moderate',
      startAt: DateTime(2026, 1, 10, 8),
    );
    await db.addWeightLog(
      WeightLogsCompanion.insert(
        id: 'w-68',
        weightKg: 68,
        loggedAt: DateTime(2026, 1, 20),
      ),
    );
    await db.updateProfileWeight(68);
  }

  Widget app({
    required DateTime now,
    required List<WeightPlan> plans,
    required Profile profile,
    required List<WeightLog> logs,
    ThemeData? theme,
    double textScale = 1,
  }) {
    WeightPlan? active;
    for (final plan in plans) {
      if (plan.isActive) {
        active = plan;
        break;
      }
    }
    final router = GoRouter(
      initialLocation: '/settings/plans',
      routes: [
        GoRoute(
          path: '/settings/plans',
          builder: (context, state) => const PlansScreen(),
        ),
        GoRoute(
          path: '/settings/plans/new',
          builder: (context, state) => const NewPlanScreen(),
        ),
        GoRoute(
          path: '/settings/targets',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('每日目标页'))),
        ),
      ],
    );
    addTearDown(router.dispose);
    return ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        profileProvider.overrideWith((ref) => Stream.value(profile)),
        weightLogsProvider.overrideWith((ref) => Stream.value(logs)),
        weightPlansProvider.overrideWith((ref) => Stream.value(plans)),
        activePlanProvider.overrideWith((ref) => Stream.value(active)),
        nowProvider.overrideWith((ref) => Stream.value(now)),
      ],
      child: MaterialApp.router(
        theme: theme ?? AppTheme.light(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }

  testWidgets('plans screen shows active progress and history and can reset', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 1, 20, 12);
    await seed(now: now);
    final plans = await db.getWeightPlans();
    final profile = (await db.getProfile())!;
    final logs = await db.getWeightLogs();

    await tester.pumpWidget(
      app(now: now, plans: plans, profile: profile, logs: logs),
    );
    await tester.pumpAndSettle();

    expect(find.text('减脂计划'), findsWidgets);
    expect(find.text('第二阶段'), findsOneWidget);
    expect(find.text('进行中'), findsOneWidget);
    expect(find.textContaining('第 11 天'), findsWidgets);
    expect(find.text('57%'), findsOneWidget);
    expect(find.text('距目标还差 3.0 kg'), findsOneWidget);
    expect(find.text('调整目标'), findsOneWidget);
    expect(find.text('重置计划'), findsOneWidget);
    expect(find.text('历史计划'), findsOneWidget);
    expect(find.text('第一阶段'), findsOneWidget);
    expect(find.text('已结束'), findsOneWidget);
    expect(find.text('新建计划'), findsOneWidget);

    await tester.tap(find.text('重置计划'));
    await tester.pumpAndSettle();
    expect(find.text('重置当前计划？'), findsOneWidget);
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();

    final active = await db.getActivePlan();
    expect(active!.startWeightKg, 68);
    expect(active.name, '第二阶段');
    expect(await db.getGoalMilestones(), isEmpty);
    expect(find.textContaining('计划已重置'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('new plan form creates a plan and archives the current one', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 1, 20, 12);
    await seed(now: now, withHistory: false);
    final plans0 = await db.getWeightPlans();
    final profile0 = (await db.getProfile())!;
    final logs0 = await db.getWeightLogs();

    await tester.pumpWidget(
      app(now: now, plans: plans0, profile: profile0, logs: logs0),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('新建计划'));
    await tester.pumpAndSettle();

    expect(find.text('新建计划'), findsWidgets);
    expect(find.text('预计每日热量目标'), findsOneWidget);
    expect(find.text('创建计划'), findsOneWidget);
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(3));
    await tester.enterText(fields.at(0), '夏日计划');
    await tester.enterText(fields.at(2), '62');
    await tester.pump();

    await tester.tap(find.text('活跃'));
    await tester.pump();
    expect(find.text('创建计划'), findsOneWidget);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('创建计划'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    final plans = await db.getWeightPlans();
    expect(plans, hasLength(2));
    final active = await db.getActivePlan();
    expect(active!.name, '夏日计划');
    expect(active.goalWeightKg, 62);
    expect(active.activityLevel, 'active');
    expect(active.isActive, isTrue);
    final old = plans.firstWhere((plan) => plan.id != active.id);
    expect(old.isActive, isFalse);
    expect(old.endedAt, isNotNull);
    expect((await db.getProfile())!.goalWeightKg, 62);
    expect(find.textContaining('已开始新计划：夏日计划'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('plans and new-plan screens fit a 360x640 dark screen at 1.5x', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 1, 20, 12);
    await seed(now: now);
    final plans = await db.getWeightPlans();
    final profile = (await db.getProfile())!;
    final logs = await db.getWeightLogs();

    await tester.pumpWidget(
      app(
        now: now,
        plans: plans,
        profile: profile,
        logs: logs,
        theme: AppTheme.dark(),
        textScale: 1.5,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('第二阶段'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('历史计划'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('历史计划'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('新建计划'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('每日计划预览'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('每日计划预览'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('创建后会结束当前计划'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('创建计划'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
