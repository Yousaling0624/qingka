import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/bento.dart';
import 'package:qingka/features/settings/ai_settings_screen.dart';

class _FakeAiService extends AiService {
  _FakeAiService();

  @override
  Future<List<String>> fetchModels(AiConfig config) async => const [
    'deepseek-chat',
    'deepseek-reasoner',
  ];

  @override
  Future<void> testConnection(AiConfig config) async {}
}

Future<void> _pumpAiSettings(WidgetTester tester, AiConfig config) async {
  tester.view.physicalSize = const Size(360, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        aiConfigProvider.overrideWith((ref) async => config),
        aiServiceProvider.overrideWithValue(_FakeAiService()),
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
        dailyLimit: 20,
      ),
    );

    expect(find.text('AI 功能'), findsOneWidget);
    expect(find.text('启用 AI 功能'), findsOneWidget);
    expect(find.text('用于拍照识别、下一餐推荐和每日文案'), findsOneWidget);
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
    expect(find.text('每日上限'), findsOneWidget);
    expect(find.text('测试连接'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);
    expect(find.textContaining('拉取模型不计入'), findsOneWidget);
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

    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    expect(find.text('21'), findsOneWidget);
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
        dailyLimit: 20,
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
        dailyLimit: 20,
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
}
