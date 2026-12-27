import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/utils/nutrition.dart';
import 'package:qingka/features/settings/settings_screen.dart';

import '../../support/fixtures.dart';

void main() {
  testWidgets('settings exposes appearance controls and accent swatches', (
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
          activePlanProvider.overrideWith((ref) => Stream.value(makePlan())),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          macroTargetsProvider.overrideWithValue(
            const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('外观与通用'), findsOneWidget);
    expect(find.text('计划与方案'), findsOneWidget);
    expect(find.text('数据与工具'), findsOneWidget);
    expect(find.text('备份与同步'), findsOneWidget);
    expect(find.text('主题'), findsOneWidget);
    expect(find.text('跟随系统'), findsWidgets);
    expect(find.text('强调色'), findsOneWidget);
    expect(find.byTooltip('水鸭青'), findsOneWidget);
    expect(find.text('关闭背景模糊'), findsOneWidget);

    // Switch appearance mode; the selector keeps a single label per option.
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(find.text('深色'), findsNWidgets(2));

    // Switch to the fog-blue preset and confirm the selection is reflected.
    await tester.tap(find.byTooltip('雾蓝'));
    await tester.pumpAndSettle();
    expect(find.text('雾蓝'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings lists reminders and 我的食物 entry points', (tester) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(makePlan())),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          macroTargetsProvider.overrideWithValue(
            const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('提醒'), findsOneWidget);
    expect(find.text('已关闭 · 断食、三餐、称重与周复盘'), findsOneWidget);
    expect(find.text('减脂计划'), findsOneWidget);
    expect(find.textContaining('减脂计划 1'), findsOneWidget);
    expect(find.text('我的食物'), findsOneWidget);
    expect(find.text('管理自定义食物与 AI 识别菜品'), findsOneWidget);
    expect(find.text('WebDAV 同步'), findsOneWidget);
    expect(find.text('多设备同步记录、体重与目标'), findsOneWidget);
  });

  testWidgets('settings fits a 360x640 dark screen at 1.5x text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          activePlanProvider.overrideWith((ref) => Stream.value(makePlan())),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          macroTargetsProvider.overrideWithValue(
            const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
          aiConfigProvider.overrideWith((ref) async => AiConfig.defaults),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: const Scaffold(body: SettingsScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(find.text('外观与通用'), 200);
    await tester.pumpAndSettle();
    expect(find.text('强调色'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('清空本机数据'), 200);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
