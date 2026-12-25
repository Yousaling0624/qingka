import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/local_model_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/log/photo_flow_screen.dart';

import '../../support/local_model_fakes.dart';

class _FakeAiService extends AiService {
  _FakeAiService(this.result);

  final AiFoodResult result;

  @override
  AiFoodResult mockResult() => result;
}

AiFoodResult _demoResult() {
  return const AiFoodResult(
    mock: true,
    items: [
      AiFoodItem(
        name: '宫保鸡丁',
        grams: 200,
        calories: 400,
        proteinG: 30,
        fatG: 24,
        carbsG: 16,
        sodiumMg: 1400,
        confidence: 0.8,
        gramsMin: 160,
        gramsMax: 260,
        caloriesMin: 320,
        caloriesMax: 480,
        assumptions: ['按餐馆做法估算'],
        components: [
          AiFoodItem(
            name: '鸡丁',
            grams: 120,
            calories: 240,
            proteinG: 20,
            fatG: 14,
            carbsG: 6,
            sodiumMg: 900,
          ),
        ],
      ),
    ],
  );
}

Future<void> _pumpPhotoFlow(
  WidgetTester tester, {
  AppDatabase? db,
  Size size = const Size(390, 1800),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        aiServiceProvider.overrideWithValue(_FakeAiService(_demoResult())),
        if (db != null) databaseProvider.overrideWithValue(db),
      ],
      child: MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.light(),
        home: const Scaffold(body: SizedBox.shrink()),
      ),
    ),
  );
  navigatorKey.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) =>
          PhotoFlowScreen(mealType: 'lunch', day: DateTime(2026, 1, 15)),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('先用演示识别看看'));
  await tester.pumpAndSettle();
}

Future<void> _pumpPhotoPicker(
  WidgetTester tester, {
  required AppDatabase db,
  required LocalModelService localService,
  required AiConfig config,
}) async {
  tester.view.physicalSize = const Size(390, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        aiConfigProvider.overrideWith((ref) async => config),
        aiServiceProvider.overrideWithValue(_FakeAiService(_demoResult())),
        localModelServiceProvider.overrideWithValue(localService),
        databaseProvider.overrideWithValue(db),
      ],
      child: MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.light(),
        home: const Scaffold(body: SizedBox.shrink()),
      ),
    ),
  );
  navigatorKey.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) =>
          PhotoFlowScreen(mealType: 'lunch', day: DateTime(2026, 1, 15)),
    ),
  );
  await tester.pumpAndSettle();
}

const _cloudConfig = AiConfig(
  baseUrl: 'https://example.com/v1',
  model: 'test-model',
  apiKey: 'sk-test',
  enabled: true,
);

TextField _field(WidgetTester tester, String label) {
  return tester
      .widgetList<TextField>(find.byType(TextField))
      .firstWhere((field) => field.decoration?.labelText == label);
}

void main() {
  testWidgets('photo picker explains cloud-only mode and vision fallback', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final cloudOnly = makeLocalModelService(db, store: FakeLocalStore());
    addTearDown(cloudOnly.dispose);
    await cloudOnly.initialize();
    await _pumpPhotoPicker(
      tester,
      db: db,
      localService: cloudOnly,
      config: _cloudConfig,
    );
    expect(find.text('当前使用云端 API 识别。'), findsOneWidget);

    final standard = makeLocalModelService(
      db,
      store: FakeLocalStore(installed: {LocalModelTier.standard}),
    );
    addTearDown(standard.dispose);
    await standard.initialize();
    await _pumpPhotoPicker(
      tester,
      db: db,
      localService: standard,
      config: _cloudConfig,
    );
    expect(find.text('当前使用云端 API 识别；请求失败时会自动切换到已下载的 2B 主力档。'), findsOneWidget);

    await db.setSetting(SettingsKeys.localModelTier, LocalModelTier.lite.name);
    final lite = makeLocalModelService(
      db,
      store: FakeLocalStore(installed: {LocalModelTier.lite}),
    );
    addTearDown(lite.dispose);
    await lite.initialize();
    await _pumpPhotoPicker(
      tester,
      db: db,
      localService: lite,
      config: _cloudConfig,
    );
    expect(
      find.text('当前使用云端 API 识别；本地 0.8B 极速档不支持拍照，云端请求失败时无法回退。'),
      findsOneWidget,
    );

    await db.setSetting(
      SettingsKeys.localModelTier,
      LocalModelTier.custom.name,
    );
    final custom = makeLocalModelService(
      db,
      store: FakeLocalStore(installed: {LocalModelTier.custom}),
    );
    addTearDown(custom.dispose);
    await custom.initialize();
    await _pumpPhotoPicker(
      tester,
      db: db,
      localService: custom,
      config: _cloudConfig,
    );
    expect(
      find.text('当前使用云端 API 识别；本地「中餐定制 2B」不支持拍照，云端请求失败时无法回退。'),
      findsOneWidget,
    );
  });

  testWidgets('photo picker explains local mode and not-ready state', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    const localConfig = AiConfig(
      baseUrl: '',
      model: '',
      apiKey: '',
      enabled: true,
      engine: AiEngine.local,
    );

    final notReady = makeLocalModelService(db, store: FakeLocalStore());
    addTearDown(notReady.dispose);
    await notReady.initialize();
    await _pumpPhotoPicker(
      tester,
      db: db,
      localService: notReady,
      config: localConfig,
    );
    expect(
      find.text(
        '已选择本地模型，但模型尚未下载或未就绪；请到「我的 → AI 功能 → 本地模型」下载 2B 主力档，或到「AI 功能」切回云端 API。',
      ),
      findsOneWidget,
    );

    final ready = makeLocalModelService(
      db,
      store: FakeLocalStore(installed: {LocalModelTier.standard}),
    );
    addTearDown(ready.dispose);
    await ready.initialize();
    await _pumpPhotoPicker(
      tester,
      db: db,
      localService: ready,
      config: localConfig,
    );
    expect(find.text('当前使用本地模型离线识别，照片不会上传；首次识别需要几秒载入模型。'), findsOneWidget);
  });

  testWidgets(
    'photo picker covers disabled AI, lite limits and unsupported local',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const localConfig = AiConfig(
        baseUrl: '',
        model: '',
        apiKey: '',
        enabled: true,
        engine: AiEngine.local,
      );

      final standard = makeLocalModelService(
        db,
        store: FakeLocalStore(installed: {LocalModelTier.standard}),
      );
      addTearDown(standard.dispose);
      await standard.initialize();
      await _pumpPhotoPicker(
        tester,
        db: db,
        localService: standard,
        config: _cloudConfig.copyWith(enabled: false),
      );
      expect(
        find.text('AI 功能已在「我的 → AI 功能」关闭；拍照识别暂不可用，可先手动添加，或到设置中重新启用 AI 功能。'),
        findsOneWidget,
      );
      expect(find.textContaining('当前使用本地模型离线识别'), findsNothing);

      final lite = makeLocalModelService(
        db,
        store: FakeLocalStore(installed: {LocalModelTier.lite}),
      );
      addTearDown(lite.dispose);
      await db.setSetting(
        SettingsKeys.localModelTier,
        LocalModelTier.lite.name,
      );
      await lite.initialize();
      await _pumpPhotoPicker(
        tester,
        db: db,
        localService: lite,
        config: const AiConfig(
          baseUrl: 'https://example.com/v1',
          model: 'test-model',
          apiKey: '',
          enabled: true,
        ),
      );
      expect(
        find.text(
          '本地已下载 0.8B 极速档，仅支持文字单品记录，不支持拍照识别；请在「我的 → AI 功能」完善云端配置，或到「本地模型」切换到 2B 主力档。',
        ),
        findsOneWidget,
      );

      await _pumpPhotoPicker(
        tester,
        db: db,
        localService: lite,
        config: localConfig,
      );
      expect(
        find.text(
          '当前使用 0.8B 极速档，只支持文字单品记录，不支持拍照识别；请到「我的 → AI 功能 → 本地模型」切换到 2B 主力档，或到「AI 功能」切换为云端 API。',
        ),
        findsOneWidget,
      );

      final unsupported = makeLocalModelService(
        db,
        platform: const LocalModelPlatformSupport(
          supported: false,
          reason: '当前设备为 32 位架构，暂不支持本地模型推理',
        ),
      );
      addTearDown(unsupported.dispose);
      await unsupported.initialize();
      await _pumpPhotoPicker(
        tester,
        db: db,
        localService: unsupported,
        config: localConfig,
      );
      expect(
        find.text('已选择本地模型，但当前设备不支持本地模型推理；请到「我的 → AI 功能」切回云端 API。'),
        findsOneWidget,
      );
    },
  );

  testWidgets('edit sheet recalculates nutrition when portion changes', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await _pumpPhotoFlow(tester, db: db);

    await tester.tap(find.text('宫保鸡丁'));
    await tester.pumpAndSettle();

    expect(find.text('修改识别结果'), findsOneWidget);
    expect(_field(tester, '份量').controller!.text, '200');
    expect(_field(tester, '热量').controller!.text, '400');
    expect(_field(tester, '蛋白').controller!.text, '30');
    expect(_field(tester, '脂肪').controller!.text, '24');
    expect(_field(tester, '碳水').controller!.text, '16');
    expect(_field(tester, '钠').controller!.text, '1400');

    final grams = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '份量',
    );
    await tester.enterText(grams, '300');
    await tester.pump();
    expect(_field(tester, '热量').controller!.text, '600');
    expect(_field(tester, '蛋白').controller!.text, '45');
    expect(_field(tester, '脂肪').controller!.text, '36');
    expect(_field(tester, '碳水').controller!.text, '24');
    expect(_field(tester, '钠').controller!.text, '2100');

    // A manual nutrition edit is kept when the portion changes again.
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == '热量',
      ),
      '999',
    );
    await tester.pump();
    expect(find.text('按份量重算'), findsOneWidget);
    await tester.enterText(grams, '100');
    await tester.pump();
    expect(_field(tester, '热量').controller!.text, '999');

    // Explicit recalculation uses the original baseline at the new portion.
    await tester.tap(find.text('按份量重算'));
    await tester.pump();
    expect(_field(tester, '热量').controller!.text, '200');
    expect(_field(tester, '蛋白').controller!.text, '15');
    expect(_field(tester, '脂肪').controller!.text, '12');
    expect(_field(tester, '碳水').controller!.text, '8');
    expect(_field(tester, '钠').controller!.text, '700');

    await tester.tap(find.text('保存修改'));
    await tester.pumpAndSettle();

    expect(find.text('100 g'), findsOneWidget);
    expect(find.text('200 kcal'), findsNWidgets(2));
    expect(find.text('蛋白 15g · 脂肪 12g · 碳水 8g'), findsOneWidget);
    expect(find.text('份量 80–130g · 热量 160–240 kcal'), findsOneWidget);

    // Components stay proportional to the edited portion.
    await tester.tap(find.textContaining('包含 1 项'));
    await tester.pump();
    expect(find.text('鸡丁'), findsOneWidget);
    expect(find.text('60 g · 120 kcal'), findsOneWidget);

    await tester.tap(find.textContaining('保存到午餐'));
    await tester.pumpAndSettle();
    final rows = await db.select(db.mealEntries).get();
    expect(rows, hasLength(1));
    final saved = rows.single;
    expect(saved.grams, 100);
    expect(saved.calories, 200);
    expect(saved.proteinG, 15);
    expect(saved.fatG, 12);
    expect(saved.carbsG, 8);
    expect(saved.sodiumMg, 700);
  });

  testWidgets('portion dialog on the card scales nutrition and ranges', (
    tester,
  ) async {
    await _pumpPhotoFlow(tester);

    await tester.tap(find.text('200 g'));
    await tester.pumpAndSettle();
    expect(find.text('修改 宫保鸡丁 的份量'), findsOneWidget);

    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == '可食部分',
      ),
      '300',
    );
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(find.text('300 g'), findsOneWidget);
    expect(find.text('600 kcal'), findsNWidgets(2));
    expect(find.text('蛋白 45g · 脂肪 36g · 碳水 24g'), findsOneWidget);
    expect(find.text('份量 240–390g · 热量 480–720 kcal'), findsOneWidget);

    await tester.tap(find.textContaining('包含 1 项'));
    await tester.pump();
    expect(find.text('180 g · 360 kcal'), findsOneWidget);
  });

  testWidgets('edit sheet fits a small screen at 1.5x text scale', (
    tester,
  ) async {
    await _pumpPhotoFlow(tester, size: const Size(360, 640), textScale: 1.5);

    await tester.tap(find.text('宫保鸡丁'));
    await tester.pumpAndSettle();

    expect(find.text('修改识别结果'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
