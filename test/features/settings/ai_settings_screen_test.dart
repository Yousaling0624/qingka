import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/local_model_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/bento.dart';
import 'package:qingka/features/settings/ai_settings_screen.dart';

import '../../support/local_model_fakes.dart';

class _FakeAiService extends AiService {
  _FakeAiService({this.testGate, this.testError});

  final Completer<void>? testGate;
  final String? testError;
  final savedEngines = <AiEngine>[];
  final testCalls = <AiConfig>[];

  @override
  Future<List<String>> fetchModels(AiConfig config) async => const [
    'deepseek-chat',
    'deepseek-reasoner',
  ];

  @override
  Future<void> testConnection(AiConfig config) async {
    testCalls.add(config);
    final gate = testGate;
    if (gate != null) await gate.future;
    final error = testError;
    if (error != null) throw AiException(error);
  }

  @override
  Future<void> saveEngine(AiEngine engine, AppDatabase db) async {
    savedEngines.add(engine);
  }
}

Future<void> _pumpAiSettings(
  WidgetTester tester,
  AiConfig config, {
  List<Override> overrides = const [],
  AiService? aiService,
}) async {
  tester.view.physicalSize = const Size(360, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        aiConfigProvider.overrideWith((ref) async => config),
        aiServiceProvider.overrideWithValue(aiService ?? _FakeAiService()),
        ...overrides,
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const AiSettingsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('AI settings shows DeepSeek defaults and model picker', (
    tester,
  ) async {
    await _pumpAiSettings(
      tester,
      const AiConfig(
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-chat',
        apiKey: 'test-key',
        enabled: true,
      ),
    );

    expect(find.text('AI 功能'), findsOneWidget);
    expect(find.text('启用 AI 功能'), findsOneWidget);
    expect(find.text('用于拍照识别、一句话记录、推荐和每日文案'), findsOneWidget);
    expect(find.text('DeepSeek'), findsOneWidget);
    expect(find.text('OpenAI'), findsOneWidget);
    expect(find.text('自定义'), findsOneWidget);
    expect(find.text('Base URL'), findsOneWidget);
    expect(find.text('https://api.deepseek.com/v1'), findsOneWidget);
    expect(find.text('模型'), findsOneWidget);
    expect(find.text('deepseek-chat'), findsOneWidget);
    expect(find.text('API Key'), findsOneWidget);
    expect(find.text('••••••'), findsOneWidget);
    expect(find.text('test-key'), findsNothing);
    expect(find.text('每日上限'), findsNothing);
    expect(find.text('测试连接'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);
    expect(find.textContaining('拉取模型不计入'), findsNothing);
    expect(find.text('API Key 仅保存在本机安全存储，不会写入备份。'), findsOneWidget);
    expect(
      tester
          .widget<AppSegmentedControl<AiPreset>>(
            find.byType(AppSegmentedControl<AiPreset>),
          )
          .selected,
      AiPreset.deepSeek,
    );

    await tester.tap(find.byIcon(Icons.visibility_off_rounded));
    await tester.pumpAndSettle();
    expect(find.text('test-key'), findsOneWidget);

    await tester.tap(find.text('OpenAI'));
    await tester.pumpAndSettle();
    expect(find.text('https://api.openai.com/v1'), findsOneWidget);
    expect(
      tester
          .widget<AppSegmentedControl<AiPreset>>(
            find.byType(AppSegmentedControl<AiPreset>),
          )
          .selected,
      AiPreset.openAi,
    );

    await tester.tap(find.text('模型'));
    await tester.pumpAndSettle();
    expect(find.text('选择模型'), findsOneWidget);
    expect(find.text('搜索模型'), findsOneWidget);
    expect(find.text('拉取模型'), findsOneWidget);
    expect(find.text('手动输入'), findsOneWidget);
    expect(find.text('确认'), findsOneWidget);

    await tester.tap(find.text('拉取模型'));
    await tester.pumpAndSettle();
    expect(find.text('重新拉取'), findsOneWidget);
    expect(find.text('deepseek-reasoner'), findsOneWidget);

    await tester.tap(find.text('deepseek-reasoner'));
    await tester.pumpAndSettle();
    expect(find.text('选择模型'), findsNothing);
    expect(find.text('deepseek-reasoner'), findsOneWidget);
  });

  testWidgets('http base URL is accepted for local model servers', (
    tester,
  ) async {
    await _pumpAiSettings(
      tester,
      const AiConfig(
        baseUrl: 'http://127.0.0.1:3425/v1',
        model: 'deepseek-chat',
        apiKey: 'test-key',
        enabled: true,
      ),
    );

    expect(find.text('http://127.0.0.1:3425/v1'), findsOneWidget);
    expect(find.text('Base URL 必须使用 https://'), findsNothing);
    expect(find.textContaining('API Key 会以明文传输'), findsOneWidget);

    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(find.text('连接成功'), findsWidgets);

    await tester.tap(find.text('模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('拉取模型'));
    await tester.pumpAndSettle();
    expect(find.text('deepseek-reasoner'), findsOneWidget);
  });

  testWidgets('legacy custom config stays editable as 自定义', (tester) async {
    await _pumpAiSettings(
      tester,
      const AiConfig(
        baseUrl: 'https://legacy.example.com/v1',
        model: 'legacy-vision-model',
        apiKey: '',
        enabled: true,
      ),
    );

    expect(find.text('https://legacy.example.com/v1'), findsOneWidget);
    expect(find.text('legacy-vision-model'), findsOneWidget);
    expect(find.text('未填写'), findsOneWidget);
    expect(
      tester
          .widget<AppSegmentedControl<AiPreset>>(
            find.byType(AppSegmentedControl<AiPreset>),
          )
          .selected,
      AiPreset.custom,
    );
  });

  testWidgets('engine switch persists immediately without saving the form', (
    tester,
  ) async {
    final fake = _FakeAiService();
    await _pumpAiSettings(
      tester,
      const AiConfig(
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-chat',
        apiKey: 'test-key',
        enabled: true,
      ),
      aiService: fake,
    );

    final control = find.byType(AppSegmentedControl<AiEngine>);
    expect(
      tester.widget<AppSegmentedControl<AiEngine>>(control).selected,
      AiEngine.cloud,
    );
    expect(
      find.text('优先使用云端 API；下载本地模型后，未配置 Key 或请求失败时可自动回退。'),
      findsOneWidget,
    );

    await tester.tap(find.descendant(of: control, matching: find.text('本地模型')));
    await tester.pumpAndSettle();

    expect(fake.savedEngines, [AiEngine.local]);
    expect(
      tester.widget<AppSegmentedControl<AiEngine>>(control).selected,
      AiEngine.local,
    );
    expect(find.text('已选择本地模型，但模型尚未就绪；请在下方「本地模型」下载或切换档位。'), findsOneWidget);

    await tester.tap(
      find.descendant(of: control, matching: find.text('云端 API')),
    );
    await tester.pumpAndSettle();
    expect(fake.savedEngines, [AiEngine.local, AiEngine.cloud]);
    expect(
      tester.widget<AppSegmentedControl<AiEngine>>(control).selected,
      AiEngine.cloud,
    );
  });

  testWidgets('local engine with a ready tier explains fixed offline mode', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);
    await service.initialize();

    await _pumpAiSettings(
      tester,
      const AiConfig(
        baseUrl: '',
        model: '',
        apiKey: '',
        enabled: true,
        engine: AiEngine.local,
      ),
      overrides: [localModelServiceProvider.overrideWithValue(service)],
    );

    expect(
      tester
          .widget<AppSegmentedControl<AiEngine>>(
            find.byType(AppSegmentedControl<AiEngine>),
          )
          .selected,
      AiEngine.local,
    );
    expect(find.text('当前固定使用 2B 主力档 离线识别，不会发送云端请求。'), findsOneWidget);
    expect(find.text('测试连接'), findsNothing);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('2B 主力档 已就绪 · 当前使用本地模型识别'), findsOneWidget);
  });

  testWidgets('switching engine discards an in-flight cloud test result', (
    tester,
  ) async {
    final gate = Completer<void>();
    final fake = _FakeAiService(
      testGate: gate,
      testError: 'stale cloud failure',
    );
    await _pumpAiSettings(
      tester,
      const AiConfig(
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-chat',
        apiKey: 'test-key',
        enabled: true,
      ),
      aiService: fake,
    );

    await tester.tap(find.text('测试连接'));
    await tester.pump();
    expect(fake.testCalls, hasLength(1));
    expect(find.text('测试中…'), findsOneWidget);

    final control = find.byType(AppSegmentedControl<AiEngine>);
    await tester.tap(find.descendant(of: control, matching: find.text('本地模型')));
    await tester.pumpAndSettle();
    expect(find.text('测试连接'), findsNothing);
    expect(find.text('测试中…'), findsNothing);

    await tester.tap(
      find.descendant(of: control, matching: find.text('云端 API')),
    );
    await tester.pumpAndSettle();
    expect(find.text('未测试'), findsOneWidget);
    expect(find.text('测试连接'), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('未测试'), findsOneWidget);
    expect(find.text('stale cloud failure'), findsNothing);
    expect(find.text('失败'), findsNothing);
  });

  testWidgets('disabled AI explains that neither engine is active', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);
    await service.initialize();

    await _pumpAiSettings(
      tester,
      const AiConfig(
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-chat',
        apiKey: 'test-key',
        enabled: false,
        engine: AiEngine.local,
      ),
      overrides: [localModelServiceProvider.overrideWithValue(service)],
    );

    expect(
      find.text('AI 功能已关闭，当前不会使用云端 API 或本地模型；开启「启用 AI 功能」后生效。'),
      findsOneWidget,
    );
    expect(find.text('测试连接'), findsNothing);
  });

  testWidgets('lite tier explains its limits in cloud fallback notice', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await db.setSetting(SettingsKeys.localModelTier, LocalModelTier.lite.name);
    final store = FakeLocalStore(installed: {LocalModelTier.lite});
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);
    await service.initialize();

    await _pumpAiSettings(
      tester,
      const AiConfig(
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-chat',
        apiKey: 'test-key',
        enabled: true,
      ),
      overrides: [localModelServiceProvider.overrideWithValue(service)],
    );

    expect(
      find.text(
        '优先使用云端 API；未配置 Key 或请求失败时自动切换到 0.8B 极速档（仅文字单品，拍照与营养表 OCR 不支持回退）。',
      ),
      findsOneWidget,
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('0.8B 极速档 已就绪 · 仅文字可自动回退'), findsOneWidget);
  });

  testWidgets('unsupported device local notice points back to cloud API', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final service = makeLocalModelService(
      db,
      platform: const LocalModelPlatformSupport(
        supported: false,
        reason: '当前设备为 32 位架构，暂不支持本地模型推理',
      ),
    );
    addTearDown(service.dispose);
    await service.initialize();

    await _pumpAiSettings(
      tester,
      const AiConfig(
        baseUrl: '',
        model: '',
        apiKey: '',
        enabled: true,
        engine: AiEngine.local,
      ),
      overrides: [localModelServiceProvider.overrideWithValue(service)],
    );

    expect(
      find.text('已选择本地模型，但当前设备不支持本地模型推理；请到「本地模型」查看原因或切回云端 API。'),
      findsOneWidget,
    );
  });

  testWidgets('shows local offline model entry before any tier is installed', (
    tester,
  ) async {
    await _pumpAiSettings(
      tester,
      const AiConfig(
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-chat',
        apiKey: '',
        enabled: true,
      ),
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('本地离线识别'), findsOneWidget);
    expect(find.text('本地模型'), findsNWidgets(2));
    expect(find.text('下载本地模型（主力档、极速档或中餐定制档），离线也能识别'), findsOneWidget);
    expect(
      find.text('优先使用云端 API；下载本地模型后，未配置 Key 或请求失败时可自动回退。'),
      findsOneWidget,
    );
  });

  testWidgets('shows ready tier in local model subtitle', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);
    await service.initialize();

    await _pumpAiSettings(
      tester,
      const AiConfig(
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-chat',
        apiKey: '',
        enabled: true,
      ),
      overrides: [localModelServiceProvider.overrideWithValue(service)],
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('2B 主力档 已就绪 · 云端不可用时自动回退'), findsOneWidget);
    expect(find.text('优先使用云端 API；未配置 Key 或请求失败时自动切换到 2B 主力档。'), findsOneWidget);
  });
}
