import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/notification_health_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/settings/health_settings_screen.dart';

Future<void> _pumpScreen(
  WidgetTester tester, {
  required bool demo,
  required HealthSummary today,
  required HealthSummary status,
  NotificationHealthState notification = const NotificationHealthState(
    supported: true,
    accessGranted: false,
    items: [],
  ),
  bool notificationEnabled = true,
}) async {
  tester.view.physicalSize = const Size(360, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(
          (ref) => Stream.value({
            SettingsKeys.demoHealth: demo.toString(),
            SettingsKeys.notificationHealthEnabled: notificationEnabled
                .toString(),
          }),
        ),
        todayHealthProvider.overrideWith((ref) async => today),
        healthStatusProvider.overrideWith((ref) async => status),
        notificationHealthStateProvider.overrideWith(
          (ref) => Stream.value(notification),
        ),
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
    expect(find.text('—', findRichText: true), findsNWidgets(3));
    expect(find.text('去授权'), findsOneWidget);
    expect(find.textContaining('授权后可读取步数、活动热量、基础代谢与体重'), findsOneWidget);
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
      basalGranted: true,
      basalCalories: 2504,
      weightGranted: true,
      latestWeightKg: 72.4,
      weightAt: DateTime(2026, 1, 15, 7, 40),
    );
    await _pumpScreen(tester, demo: false, today: connected, status: connected);

    expect(find.text('已连接'), findsOneWidget);
    expect(find.text('420 kcal', findRichText: true), findsOneWidget);
    expect(find.text('8,123 步', findRichText: true), findsOneWidget);
    expect(find.text('2,504 kcal', findRichText: true), findsOneWidget);
    expect(find.textContaining('基础代谢来自 Health Connect'), findsOneWidget);
    expect(
      find.textContaining('体重 72.4 kg 来自 Health Connect（1月15日 07:40）'),
      findsOneWidget,
    );
    expect(find.textContaining('已同步到体重记录'), findsOneWidget);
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
      basalGranted: true,
      weightGranted: true,
    );
    await _pumpScreen(tester, demo: false, today: noData, status: noData);

    expect(find.text('已连接 · 今日无数据'), findsOneWidget);
    expect(find.text('已连接 Health Connect，今天还没有步数或活动热量数据。'), findsOneWidget);
    expect(find.text('0 kcal', findRichText: true), findsOneWidget);
    expect(find.text('0 步', findRichText: true), findsOneWidget);
    expect(find.textContaining('暂未写入基础代谢'), findsOneWidget);
    expect(find.text('Health Connect 暂未写入体重记录。'), findsOneWidget);
    expect(find.text('同步'), findsOneWidget);
  });

  testWidgets('notification card guides the user to grant access', (
    tester,
  ) async {
    final empty = HealthSummary.empty(access: HealthAccessState.unauthorized);
    await _pumpScreen(tester, demo: false, today: empty, status: empty);

    expect(find.text('健康通知'), findsOneWidget);
    expect(find.text('从通知读取'), findsOneWidget);
    expect(find.text('未开启通知使用权'), findsOneWidget);
    expect(find.text('去开启通知使用权'), findsOneWidget);
    expect(find.textContaining('只读取这些健康 App 的通知'), findsOneWidget);
    expect(find.text('只读取健康 App 的通知，仅存本机'), findsOneWidget);
    expect(find.text('如何开启'), findsOneWidget);
  });

  testWidgets('notification data shows values, source and current-use tag', (
    tester,
  ) async {
    final notification = NotificationHealthState(
      supported: true,
      accessGranted: true,
      items: const [],
      today: NotificationHealthSample(
        activeCalories: 280,
        steps: 7200,
        sourceLabel: '华为运动健康',
        sourcePackage: 'com.huawei.health',
        updatedAt: DateTime(2026, 1, 15, 18, 20),
      ),
    );
    await _pumpScreen(
      tester,
      demo: false,
      today: HealthSummary(
        activeCalories: 280,
        steps: 7200,
        source: '通知 · 华为运动健康',
        updatedAt: DateTime(2026, 1, 15, 18, 20),
        access: HealthAccessState.authorized,
        fromNotification: true,
      ),
      status: HealthSummary.empty(access: HealthAccessState.unauthorized),
      notification: notification,
    );

    expect(find.text('已读取 · 华为运动健康'), findsOneWidget);
    expect(find.text('280 kcal', findRichText: true), findsOneWidget);
    expect(find.text('7,200 步', findRichText: true), findsOneWidget);
    expect(find.text('来自 华为运动健康 · 更新于 1月15日 18:20'), findsOneWidget);
    expect(find.text('当前使用'), findsOneWidget);
    expect(find.text('同步最新通知'), findsOneWidget);
    expect(find.textContaining('通知更新后会自动同步'), findsOneWidget);
  });

  testWidgets('demo mode offers to switch to notification data', (
    tester,
  ) async {
    final notification = NotificationHealthState(
      supported: true,
      accessGranted: true,
      items: const [],
      today: NotificationHealthSample(
        activeCalories: 280,
        steps: 7200,
        sourceLabel: '华为运动健康',
        sourcePackage: 'com.huawei.health',
        updatedAt: DateTime(2026, 1, 15, 18, 20),
      ),
    );
    await _pumpScreen(
      tester,
      demo: true,
      today: const HealthSummary(
        activeCalories: 350,
        steps: 6288,
        source: '演示数据',
        access: HealthAccessState.demo,
      ),
      status: HealthSummary.empty(access: HealthAccessState.unauthorized),
      notification: notification,
    );

    expect(find.textContaining('通知里已读到今日活动 280 kcal、7,200 步'), findsOneWidget);
    expect(find.text('使用'), findsOneWidget);
  });

  testWidgets('disabled notification reading hides stored values', (
    tester,
  ) async {
    final notification = NotificationHealthState(
      supported: true,
      accessGranted: true,
      items: const [],
      today: NotificationHealthSample(
        activeCalories: 280,
        steps: 7200,
        sourceLabel: '华为运动健康',
        sourcePackage: 'com.huawei.health',
        updatedAt: DateTime(2026, 1, 15, 18, 20),
      ),
    );
    await _pumpScreen(
      tester,
      demo: false,
      today: const HealthSummary(
        activeCalories: 280,
        steps: 7200,
        source: '通知 · 华为运动健康',
        access: HealthAccessState.authorized,
        fromNotification: true,
      ),
      status: HealthSummary.empty(access: HealthAccessState.unauthorized),
      notification: notification,
      notificationEnabled: false,
    );

    expect(find.text('已关闭'), findsOneWidget);
    expect(find.text('开启通知读取'), findsOneWidget);
    expect(find.text('280 kcal', findRichText: true), findsNothing);
    expect(find.text('7,200 步', findRichText: true), findsNothing);
    expect(find.textContaining('来自 华为运动健康'), findsNothing);
    expect(find.textContaining('已关闭通知读取'), findsOneWidget);
  });

  testWidgets('missing weight permission is called out and offers completion', (
    tester,
  ) async {
    final partial = HealthSummary(
      activeCalories: 420,
      steps: 8123,
      source: 'Health Connect',
      updatedAt: DateTime(2026, 1, 15, 18, 30),
      access: HealthAccessState.authorized,
      stepsGranted: true,
      activeCaloriesGranted: true,
      basalGranted: true,
      basalCalories: 2504,
      weightGranted: false,
    );
    await _pumpScreen(tester, demo: false, today: partial, status: partial);

    expect(find.text('补全授权'), findsOneWidget);
    expect(find.text('未授权体重，无法读取最新体重；可点「补全授权」。'), findsOneWidget);
    expect(find.text('同步'), findsNothing);
  });

  testWidgets('missing steps permission still offers permission completion', (
    tester,
  ) async {
    final partial = HealthSummary(
      activeCalories: 420,
      steps: 0,
      source: 'Health Connect',
      updatedAt: DateTime(2026, 1, 15, 18, 30),
      access: HealthAccessState.authorized,
      stepsGranted: false,
      activeCaloriesGranted: true,
      basalGranted: true,
      basalCalories: 2504,
      weightGranted: true,
      message: '已连接，但缺少运动识别（步数）的读取权限，可点「补全授权」。',
    );
    await _pumpScreen(tester, demo: false, today: partial, status: partial);

    expect(find.text('补全授权'), findsOneWidget);
    expect(find.textContaining('缺少运动识别（步数）'), findsOneWidget);
    expect(find.text('同步'), findsNothing);
  });
}
