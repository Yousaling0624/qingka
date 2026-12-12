import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/settings/ai_settings_screen.dart';

void main() {
  testWidgets('AI settings shows masked key, presets and the stepper', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiConfigProvider.overrideWith(
            (ref) async => const AiConfig(
              baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
              model: 'qwen3-vl-plus',
              apiKey: 'test-key',
              enabled: true,
              dailyLimit: 20,
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const AiSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('AI 识别'), findsOneWidget);
    expect(find.text('启用拍照识别'), findsOneWidget);
    expect(find.text('未配置 Key 时使用演示结果'), findsOneWidget);
    expect(find.text('模型'), findsOneWidget);
    expect(find.text('Qwen3-VL-Plus'), findsOneWidget);
    expect(find.text('Flash'), findsOneWidget);
    expect(find.text('连接'), findsOneWidget);
    expect(find.text('Base URL'), findsOneWidget);
    expect(find.text('模型名'), findsOneWidget);
    expect(find.text('API Key'), findsOneWidget);
    expect(find.text('••••••'), findsOneWidget);
    expect(find.text('test-key'), findsNothing);
    expect(find.text('每日上限'), findsOneWidget);
    expect(find.text('未测试'), findsOneWidget);
    expect(find.text('测试连接'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);
    expect(find.text('仅保存在本机，不会写入备份'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.visibility_off_rounded));
    await tester.pumpAndSettle();
    expect(find.text('test-key'), findsOneWidget);

    await tester.tap(find.text('Flash'));
    await tester.pumpAndSettle();
    expect(find.text('qwen3-vl-flash'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    expect(find.text('21'), findsOneWidget);
  });
}
