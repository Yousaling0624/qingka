import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/ai_target_service.dart';
import 'package:qingka/core/services/weight_plan_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/settings/targets_screen.dart';

class _FakeAiService extends AiService {
  _FakeAiService(this.response);

  final String response;
  List<Map<String, dynamic>>? lastMessages;

  @override
  Future<String> chatCompletion({
    required AiConfig config,
    required List<Map<String, dynamic>> messages,
    double? temperature = 0.2,
    int maxTokens = 700,
    bool jsonMode = false,
    bool visionRequest = false,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    lastMessages = messages;
    return response;
  }
}

const _readyConfig = AiConfig(
  baseUrl: 'https://api.deepseek.com/v1',
  model: 'deepseek-chat',
  apiKey: 'test',
  enabled: true,
);

const _localConfig = AiConfig(
  baseUrl: 'https://api.deepseek.com/v1',
  model: 'deepseek-chat',
  apiKey: '',
  enabled: false,
);

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> seed({
    double weightKg = 75,
    double goalWeightKg = 65,
    double weeklyRateKg = -0.5,
  }) async {
    await db.saveProfile(
      ProfilesCompanion.insert(
        sex: 'male',
        birthYear: 1996,
        heightCm: 175,
        weightKg: weightKg,
        goalWeightKg: goalWeightKg,
        activityLevel: 'moderate',
        weeklyRateKg: weeklyRateKg,
        onboardingDone: const Value(true),
      ),
    );
    await WeightPlanService(db).createPlan(
      name: '减脂计划 1',
      startWeightKg: weightKg,
      goalWeightKg: goalWeightKg,
      weeklyRateKg: weeklyRateKg,
      activityLevel: 'moderate',
    );
  }

  Future<ProviderContainer> makeContainer({
    required AiConfig config,
    AiService? aiService,
  }) async {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        todayHealthProvider.overrideWith(
          (ref) async =>
              const HealthSummary(activeCalories: 0, steps: 0, source: 'test'),
        ),
        aiConfigProvider.overrideWith((ref) async => config),
        if (aiService != null)
          targetPlanServiceProvider.overrideWithValue(
            TargetPlanService(cache: SettingsTargetCache(db), ai: aiService),
          ),
      ],
    );
    addTearDown(container.dispose);
    final subscriptions = <ProviderSubscription<dynamic>>[
      container.listen(profileProvider, (_, _) {}),
      container.listen(targetsProvider, (_, _) {}),
      container.listen(settingsProvider, (_, _) {}),
      container.listen(activePlanProvider, (_, _) {}),
      container.listen(weightLogsProvider, (_, _) {}),
      container.listen(todayHealthProvider, (_, _) {}),
      container.listen(aiConfigProvider, (_, _) {}),
      container.listen(sevenDayAverageProvider, (_, _) {}),
      container.listen(todayEntriesProvider, (_, _) {}),
      container.listen(daySummariesProvider, (_, _) {}),
    ];
    addTearDown(() {
      for (final subscription in subscriptions) {
        subscription.close();
      }
    });
    await container.read(profileProvider.future);
    await container.read(targetsProvider.future);
    await container.read(settingsProvider.future);
    await container.read(activePlanProvider.future);
    await container.read(weightLogsProvider.future);
    await container.read(todayHealthProvider.future);
    await container.read(aiConfigProvider.future);
    await container.read(todayEntriesProvider.future);
    await container.read(sevenDayAverageProvider.future);
    await container.read(daySummariesProvider.future);
    return container;
  }

  Future<void> openTargets(
    WidgetTester tester,
    ProviderContainer container, {
    ThemeData? theme,
    double textScale = 1,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme ?? AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child ?? const SizedBox.shrink(),
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const TargetsScreen()),
                  ),
                  child: const Text('open targets'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open targets'));
    await tester.pumpAndSettle();
  }

  testWidgets('weekly rate slider syncs the deficit and saves both', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await seed();
    final container = await makeContainer(config: _localConfig);
    await openTargets(tester, container);

    expect(find.text('每日目标'), findsOneWidget);
    expect(find.text('每周减重速度'), findsOneWidget);
    expect(find.text('每周 0.50 kg'), findsOneWidget);
    expect(find.textContaining('对应每日缺口约 550 kcal/天'), findsOneWidget);

    tester.widget<Slider>(find.byType(Slider)).onChanged!(-0.75);
    await tester.pump();

    expect(find.text('每周 0.75 kg'), findsOneWidget);
    expect(find.textContaining('对应每日缺口约 825 kcal/天'), findsOneWidget);
    expect(find.text('825'), findsOneWidget);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('保存为目标'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    final profile = await db.getProfile();
    expect(profile!.weeklyRateKg, closeTo(-0.75, 0.001));
    expect(await db.getSetting(SettingsKeys.fixedDeficit), '825');
    final active = await db.getActivePlan();
    expect(active!.weeklyRateKg, closeTo(-0.75, 0.001));
    expect(active.dailyDeficit, 825);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('AI auto plan uses the selected weekly rate and deficit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await seed(weightKg: 110, goalWeightKg: 100);
    final ai = _FakeAiService(
      '{"calories":2099,"protein_g":160,"fat_g":70,"carbs_g":207,'
      '"sodium_mg":2000,"deficit_kcal":400,"reason":"按每周目标"}',
    );
    final container = await makeContainer(config: _readyConfig, aiService: ai);
    await openTargets(tester, container);

    tester.widget<Slider>(find.byType(Slider)).onChanged!(-0.75);
    await tester.pump();
    expect(find.text('825'), findsOneWidget);

    await tester.tap(find.text('AI 自动计划'));
    await tester.pumpAndSettle();

    final prompt = ai.lastMessages!.last['content'] as String;
    expect(prompt, contains('每周减重目标：0.75 kg/周'));
    expect(prompt, contains('用户设定每日缺口：825'));
    expect(prompt, contains('本次目标摄入：1674'));
    expect(prompt, contains('计划缺口：825'));

    // TDEE 2499 - 825 = 1674 kcal, even though the model answered 2099/400.
    expect(find.text('1674'), findsOneWidget);
    expect(find.text('825'), findsOneWidget);
    expect(find.textContaining('已按你设定的每日缺口 825 kcal 校正'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('local engine target hint points back to cloud API', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await seed();
    final container = await makeContainer(
      config: _readyConfig.copyWith(engine: AiEngine.local),
    );
    await openTargets(tester, container);

    await tester.scrollUntilVisible(
      find.textContaining('当前识别方式为本地模型'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        '当前识别方式为本地模型，AI 自动计划仅在云端 API 模式可用；在「我的 → AI 功能」切回云端 API 后可让 AI 自动计划。',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('targets screen fits 360x640 dark at 1.5x', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await seed();
    final container = await makeContainer(config: _localConfig);
    await openTargets(
      tester,
      container,
      theme: AppTheme.dark(),
      textScale: 1.5,
    );

    expect(find.text('每周减重速度'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('自动计划优先读取'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('自动计划优先读取'), findsOneWidget);
    expect(find.text('保存为目标'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
