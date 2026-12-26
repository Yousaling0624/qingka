import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/reminders.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/reminder_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/common.dart';
import 'package:qingka/features/settings/reminders_screen.dart';

class _FakeBackend implements ReminderBackend {
  int initializeCalls = 0;
  int requestPermissionCalls = 0;
  bool enabled = true;
  bool permissionResult = true;
  bool failSync = false;
  int openSettingsCalls = 0;
  final shown = <ScheduledReminder>[];
  final canceled = <int>[];
  final daily = <ScheduledReminder>[];

  @override
  Future<void> initialize() async {
    initializeCalls++;
  }

  @override
  Future<bool> notificationsEnabled() async => enabled;

  @override
  Future<bool> requestPermission() async {
    requestPermissionCalls++;
    enabled = permissionResult;
    return permissionResult;
  }

  @override
  Future<void> openSystemSettings() async {
    openSettingsCalls++;
  }

  @override
  Future<void> cancel(int id) async {
    if (failSync) throw StateError('backend unavailable');
    canceled.add(id);
  }

  @override
  Future<void> scheduleDaily(ScheduledReminder reminder) async {
    daily.add(reminder);
  }

  @override
  Future<void> scheduleWeekly(ScheduledReminder reminder) async {}

  @override
  Future<void> showNow(ScheduledReminder reminder) async {
    shown.add(reminder);
  }
}

class _FakeStore implements ReminderSettingsStore {
  _FakeStore(this.values, this.onChange);

  final Map<String, String> values;
  final void Function() onChange;
  final saved = <Map<String, String>>[];

  @override
  Future<void> save(Map<String, String> changes) async {
    saved.add(Map.of(changes));
    values.addAll(changes);
    onChange();
  }
}

class _Harness {
  _Harness(Map<String, String> initial, {this.permissionEnabled = true})
    : values = Map.of(initial);

  final Map<String, String> values;
  final bool permissionEnabled;
  final backend = _FakeBackend();
  final controller = StreamController<void>.broadcast();
  late final store = _FakeStore(values, () => controller.add(null));
  late final service = ReminderService(backend);

  void dispose() {
    controller.close();
  }

  Widget app() {
    return ProviderScope(
      overrides: [
        settingsProvider.overrideWith((ref) async* {
          yield Map<String, String>.of(values);
          await for (final _ in controller.stream) {
            yield Map<String, String>.of(values);
          }
        }),
        reminderServiceProvider.overrideWithValue(service),
        reminderSettingsStoreProvider.overrideWithValue(store),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const RemindersScreen(),
      ),
    );
  }
}

Future<_Harness> _pump(
  WidgetTester tester, {
  Map<String, String> initial = const {},
  bool permissionEnabled = true,
}) async {
  tester.view.physicalSize = const Size(390, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final harness = _Harness(initial, permissionEnabled: permissionEnabled)
    ..backend.enabled = permissionEnabled
    ..backend.permissionResult = permissionEnabled;
  addTearDown(harness.dispose);
  await tester.pumpWidget(harness.app());
  await tester.pumpAndSettle();
  return harness;
}

FeatureSwitch _switch(WidgetTester tester, String key) =>
    tester.widget<FeatureSwitch>(find.byKey(Key(key)));

void main() {
  testWidgets('defaults show every section with reminders off', (tester) async {
    await _pump(tester);

    expect(find.text('提醒'), findsOneWidget);
    expect(find.text('本地通知 · 不联网'), findsOneWidget);
    expect(find.text('启用提醒'), findsOneWidget);
    expect(find.text('默认关闭，开启后按下方设置发送通知'), findsOneWidget);
    expect(_switch(tester, 'reminder-master-switch').value, isFalse);
    expect(find.text('断食窗口提醒'), findsOneWidget);
    expect(find.textContaining('开始与结束各提醒一次 · 12:00–20:00'), findsOneWidget);
    expect(find.text('早餐提醒'), findsOneWidget);
    expect(find.text('午餐提醒'), findsOneWidget);
    expect(find.text('晚餐提醒'), findsOneWidget);
    expect(find.text('每日称重'), findsOneWidget);
    expect(find.text('每周复盘'), findsOneWidget);
    expect(find.text('复盘日'), findsNothing);
    expect(find.text('08:00'), findsOneWidget);
    expect(find.text('12:00'), findsOneWidget);
    expect(find.text('18:00'), findsOneWidget);
    expect(find.text('07:30'), findsOneWidget);
    expect(find.text('20:00'), findsOneWidget);
    expect(find.text('发送测试提醒'), findsOneWidget);
    expect(find.byKey(const Key('reminder-breakfast-switch')), findsOneWidget);
    expect(_switch(tester, 'reminder-breakfast-switch').value, isFalse);
    expect(_switch(tester, 'reminder-lunch-switch').value, isFalse);
    expect(_switch(tester, 'reminder-dinner-switch').value, isFalse);
    expect(_switch(tester, 'reminder-weigh-switch').value, isFalse);
    expect(_switch(tester, 'reminder-weekly-switch').value, isFalse);
    expect(_switch(tester, 'reminder-fasting-switch').value, isTrue);
  });

  testWidgets('shows a retry notice when reminder scheduling fails', (
    tester,
  ) async {
    final harness = await _pump(tester);
    harness.backend.failSync = true;
    final container = ProviderScope.containerOf(
      tester.element(find.byType(RemindersScreen)),
    );

    await container
        .read(reminderSyncProvider.notifier)
        .sync(
          settings: const ReminderSettings(enabled: true, lunchEnabled: true),
          fastingPlan: FastingPlan.defaults,
        );
    await tester.pumpAndSettle();

    expect(find.textContaining('系统提醒调度失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('fasting tile reflects a disabled fasting plan', (tester) async {
    await _pump(tester, initial: {SettingsKeys.fastingEnabled: 'false'});

    expect(find.textContaining('轻断食已关闭'), findsOneWidget);
  });

  testWidgets('toggling breakfast saves only that key', (tester) async {
    final harness = await _pump(tester);

    await tester.tap(find.byKey(const Key('reminder-breakfast-switch')));
    await tester.pumpAndSettle();

    expect(harness.store.saved, [
      {SettingsKeys.reminderBreakfastEnabled: 'true'},
    ]);
    expect(_switch(tester, 'reminder-breakfast-switch').value, isTrue);
  });

  testWidgets('master switch is blocked when system permission is denied', (
    tester,
  ) async {
    final denied = await _pump(tester, permissionEnabled: false);

    await tester.tap(find.byKey(const Key('reminder-master-switch')));
    await tester.pumpAndSettle();

    expect(find.text('系统通知权限未开启，无法启用提醒'), findsOneWidget);
    expect(find.text('系统通知权限未开启，开启提醒前请先允许通知。'), findsOneWidget);
    expect(find.text('去设置'), findsOneWidget);
    expect(denied.backend.initializeCalls, 1);
    expect(denied.backend.requestPermissionCalls, 1);
    expect(denied.store.saved, isEmpty);
    expect(_switch(tester, 'reminder-master-switch').value, isFalse);
  });

  testWidgets('denied permission offers settings link before enabling', (
    tester,
  ) async {
    final denied = await _pump(tester, permissionEnabled: false);

    expect(find.text('系统通知权限未开启，开启提醒前请先允许通知。'), findsOneWidget);
    await tester.tap(find.text('去设置'));
    await tester.pumpAndSettle();
    expect(denied.backend.openSettingsCalls, 1);
  });

  testWidgets('master switch enables reminders after permission is granted', (
    tester,
  ) async {
    final allowed = await _pump(tester, permissionEnabled: true);

    await tester.tap(find.byKey(const Key('reminder-master-switch')));
    await tester.pumpAndSettle();

    expect(allowed.store.saved, [
      {SettingsKeys.remindersEnabled: 'true'},
    ]);
    expect(allowed.backend.requestPermissionCalls, 0);
    expect(_switch(tester, 'reminder-master-switch').value, isTrue);
  });

  testWidgets('master switch enables when permission was granted in settings', (
    tester,
  ) async {
    final harness = await _pump(tester, permissionEnabled: false);
    // User granted notifications in system settings without returning first.
    harness.backend.enabled = true;

    await tester.tap(find.byKey(const Key('reminder-master-switch')));
    await tester.pumpAndSettle();

    expect(harness.store.saved, [
      {SettingsKeys.remindersEnabled: 'true'},
    ]);
    expect(harness.backend.requestPermissionCalls, 0);
    expect(_switch(tester, 'reminder-master-switch').value, isTrue);
  });

  testWidgets('resuming refreshes notification permission state', (
    tester,
  ) async {
    final harness = await _pump(tester, permissionEnabled: false);
    expect(find.text('系统通知权限未开启，开启提醒前请先允许通知。'), findsOneWidget);

    harness.backend.enabled = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.text('系统通知权限未开启，开启提醒前请先允许通知。'), findsNothing);
    await tester.tap(find.byKey(const Key('reminder-master-switch')));
    await tester.pumpAndSettle();
    expect(_switch(tester, 'reminder-master-switch').value, isTrue);
  });

  testWidgets('enabled without OS permission shows notice and settings link', (
    tester,
  ) async {
    final harness = await _pump(
      tester,
      initial: {SettingsKeys.remindersEnabled: 'true'},
      permissionEnabled: false,
    );

    expect(find.text('系统通知权限未开启，提醒不会弹出。'), findsOneWidget);
    await tester.tap(find.text('去设置'));
    await tester.pumpAndSettle();
    expect(harness.backend.openSettingsCalls, 1);
  });

  testWidgets('weekly review reveals weekday selector and saves weekday', (
    tester,
  ) async {
    final harness = await _pump(
      tester,
      initial: {SettingsKeys.remindersEnabled: 'true'},
    );

    await tester.tap(find.byKey(const Key('reminder-weekly-switch')));
    await tester.pumpAndSettle();

    expect(find.text('复盘日'), findsOneWidget);
    expect(find.text('周一'), findsOneWidget);
    expect(find.text('周日'), findsOneWidget);
    expect(harness.store.saved.last, {
      SettingsKeys.reminderWeeklyEnabled: 'true',
    });

    await tester.tap(find.text('周五'));
    await tester.pumpAndSettle();

    expect(harness.store.saved.last, {SettingsKeys.reminderWeeklyWeekday: '5'});
    expect(find.textContaining('每周五 20:00'), findsOneWidget);
    expect(find.text('周五 · 回顾本周缺口与体重变化'), findsOneWidget);
  });

  testWidgets('tapping a reminder row opens the time sheet', (tester) async {
    final harness = await _pump(tester);

    await tester.tap(find.text('早餐提醒'));
    await tester.pumpAndSettle();

    expect(find.text('早餐提醒时间'), findsOneWidget);
    expect(find.byType(CupertinoPicker), findsNWidgets(2));

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('早餐提醒时间'), findsNothing);
    expect(harness.store.saved, isEmpty);

    await tester.tap(find.text('早餐提醒'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CupertinoPicker).first, const Offset(0, -80));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    expect(harness.store.saved, hasLength(1));
    expect(
      harness.store.saved.single.keys.single,
      SettingsKeys.reminderBreakfastMinutes,
    );
  });

  testWidgets('sending a test reminder uses the backend and confirms', (
    tester,
  ) async {
    final harness = await _pump(tester);

    await tester.tap(find.text('发送测试提醒'));
    await tester.pumpAndSettle();

    expect(harness.backend.shown, [ReminderService.testReminder]);
    expect(find.text('已发送测试提醒'), findsOneWidget);
  });
}
