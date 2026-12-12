import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/settings/health_settings_screen.dart';

Future<void> _pumpScreen(
  WidgetTester tester, {
  required bool demo,
  required HealthSummary today,
  required HealthSummary status,
}) async {
  tester.view.physicalSize = const Size(360, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(
          (ref) => Stream.value({SettingsKeys.demoHealth: demo.toString()}),
        ),
        todayHealthProvider.overrideWith((ref) async => today),
        healthStatusProvider.overrideWith((ref) async => status),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const HealthSettingsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('demo mode shows demo label, numbers and notice', (tester) async {
    await _pumpScreen(
      tester,
      demo: true,
      today: HealthSummary(
        activeCalories: 350,
        steps: 6288,
        source: '演示数据',
        updatedAt: DateTime(2026, 1, 15, 17, 9),
        access: HealthAccessState.demo,
      ),
      status: HealthSummary.empty(
        access: HealthAccessState.unauthorized,
        message: '尚未授权健康数据，点「去授权」读取步数与活动热量',
      ),
    );

    expect(find.text('健康数据'), findsOneWidget);
    expect(find.text('Health Connect'), findsOneWidget);
    expect(find.text('演示数据'), findsOneWidget);
    expect(find.textContaining('当前显示演示数据'), findsOneWidget);
    expect(find.text('350 kcal', findRichText: true), findsOneWidget);
    expect(find.text('6,288 步', findRichText: true), findsOneWidget);
    expect(find.text('更新于 1月15日 17:09'), findsOneWidget);
    expect(find.text('使用演示数据'), findsOneWidget);
    expect(find.text('如何接入手表数据'), findsOneWidget);
    expect(find.textContaining('root'), findsNothing);
    expect(find.textContaining('Gadgetbridge'), findsNothing);

    await tester.tap(find.text('如何接入手表数据'));
    await tester.pumpAndSettle();
    expect(
      find.text('手表或手环能把步数和活动热量写入 Health Connect 时，轻卡就能读取。'),
      findsOneWidget,
    );
    expect(find.textContaining('未授权时步数与活动热量会显示 —'), findsOneWidget);
  });

  testWidgets('unauthorized shows dashes, authorize action and readable hint', (
    tester,
  ) async {
    final empty = HealthSummary.empty(access: HealthAccessState.unauthorized);
    await _pumpScreen(tester, demo: false, today: empty, status: empty);

    expect(find.text('未授权'), findsOneWidget);
    expect(find.text('—', findRichText: true), findsNWidgets(2));
    expect(find.text('去授权'), findsOneWidget);
    expect(find.textContaining('授权后可读取步数与活动热量'), findsOneWidget);
    expect(find.text('同步'), findsNothing);
  });

  testWidgets('provider update required offers install and update', (
    tester,
  ) async {
    const needsInstall = HealthSummary(
      activeCalories: 0,
      steps: 0,
      source: '需要安装',
      access: HealthAccessState.needsInstallOrUpdate,
      message: '需要安装或更新 Health Connect 后才能读取步数与活动热量。',
      canInstall: true,
    );
    await _pumpScreen(
      tester,
      demo: false,
      today: needsInstall,
      status: needsInstall,
    );

    expect(find.text('需要安装/更新'), findsOneWidget);
    expect(find.text('安装/更新 Health Connect'), findsOneWidget);
    expect(find.textContaining('后才能读取步数与活动热量'), findsOneWidget);
  });

  testWidgets('authorized shows connected status, real numbers and sync', (
    tester,
  ) async {
    final connected = HealthSummary(
      activeCalories: 420,
      steps: 8123,
      source: 'Health Connect',
      updatedAt: DateTime(2026, 1, 15, 18, 30),
      access: HealthAccessState.authorized,
    );
    await _pumpScreen(tester, demo: false, today: connected, status: connected);

    expect(find.text('已连接'), findsOneWidget);
    expect(find.text('420 kcal', findRichText: true), findsOneWidget);
    expect(find.text('8,123 步', findRichText: true), findsOneWidget);
    expect(find.text('同步'), findsOneWidget);
    expect(find.text('更新于 1月15日 18:30'), findsOneWidget);
    expect(find.textContaining('当前显示演示数据'), findsNothing);
  });

  testWidgets('authorized without today data shows the empty notice', (
    tester,
  ) async {
    const noData = HealthSummary(
      activeCalories: 0,
      steps: 0,
      source: 'Health Connect',
      access: HealthAccessState.authorizedNoData,
    );
    await _pumpScreen(tester, demo: false, today: noData, status: noData);

    expect(find.text('已连接 · 今日无数据'), findsOneWidget);
    expect(find.text('已连接 Health Connect，今天还没有步数或活动热量数据。'), findsOneWidget);
    expect(find.text('0 kcal', findRichText: true), findsOneWidget);
    expect(find.text('0 步', findRichText: true), findsOneWidget);
    expect(find.text('同步'), findsOneWidget);
  });
}
