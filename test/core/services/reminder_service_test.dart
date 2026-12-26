import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/reminders.dart';
import 'package:qingka/core/services/reminder_service.dart';

class _FakeReminderBackend implements ReminderBackend {
  int initializeCalls = 0;
  final canceled = <int>[];
  final daily = <ScheduledReminder>[];
  final weekly = <ScheduledReminder>[];
  final shown = <ScheduledReminder>[];
  bool enabled = true;
  bool permissionResult = true;
  bool failSync = false;
  bool failInitialize = false;
  bool requestThrows = false;
  bool checkThrows = false;
  int openSettingsCalls = 0;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (failInitialize) throw StateError('initialize failed');
  }

  @override
  Future<bool> notificationsEnabled() async {
    if (checkThrows) throw StateError('check failed');
    return enabled;
  }

  @override
  Future<bool> requestPermission() async {
    if (requestThrows) throw StateError('request failed');
    return permissionResult;
  }

  @override
  Future<void> openSystemSettings() async {
    openSettingsCalls++;
  }

  @override
  Future<void> cancel(int id) async {
    if (failSync) throw StateError('cancel failed');
    canceled.add(id);
  }

  @override
  Future<void> scheduleDaily(ScheduledReminder reminder) async {
    daily.add(reminder);
  }

  @override
  Future<void> scheduleWeekly(ScheduledReminder reminder) async {
    weekly.add(reminder);
  }

  @override
  Future<void> showNow(ScheduledReminder reminder) async {
    shown.add(reminder);
  }
}

const _plan = FastingPlan(enabled: true, startHour: 12);

void main() {
  test('sync cancels every owned id then schedules the enabled set', () async {
    final backend = _FakeReminderBackend();
    final service = ReminderService(backend);

    await service.sync(
      settings: const ReminderSettings(
        enabled: true,
        breakfastEnabled: true,
        weeklyReviewEnabled: true,
      ),
      fastingPlan: _plan,
    );

    expect(backend.initializeCalls, 1);
    expect(backend.canceled, ReminderIds.all);
    expect(backend.daily.map((r) => r.kind), [
      ReminderKind.breakfast,
      ReminderKind.fastingStart,
      ReminderKind.fastingEnd,
    ]);
    expect(backend.weekly.map((r) => r.kind), [ReminderKind.weeklyReview]);
    expect(backend.weekly.single.weekday, DateTime.sunday);
  });

  test('sync with master off only cancels existing reminders', () async {
    final backend = _FakeReminderBackend();
    final service = ReminderService(backend);

    await service.sync(settings: ReminderSettings.defaults, fastingPlan: _plan);

    expect(backend.canceled, ReminderIds.all);
    expect(backend.daily, isEmpty);
    expect(backend.weekly, isEmpty);
  });

  test('sync reports backend errors instead of throwing', () async {
    final backend = _FakeReminderBackend()..failSync = true;
    final service = ReminderService(backend);

    final result = await service.sync(
      settings: const ReminderSettings(enabled: true, lunchEnabled: true),
      fastingPlan: _plan,
    );
    expect(result.ok, isFalse);
    expect(result.message, contains('系统提醒调度失败'));
    expect(backend.daily, isEmpty);
  });

  test('initialize runs once and permission helpers use the backend', () async {
    final backend = _FakeReminderBackend();
    final service = ReminderService(backend);

    expect(await service.notificationsEnabled(), isTrue);
    backend
      ..enabled = false
      ..permissionResult = false;
    expect(await service.requestPermission(), isFalse);
    await service.openSystemSettings();
    backend.enabled = true;
    expect(await service.sendTest(), isTrue);

    expect(backend.initializeCalls, 1);
    expect(backend.openSettingsCalls, 1);
    expect(backend.shown.single, ReminderService.testReminder);
  });

  test('permission helpers still work when initialization fails', () async {
    final backend = _FakeReminderBackend()..failInitialize = true;
    final service = ReminderService(backend);

    expect(await service.notificationsEnabled(), isTrue);
    expect(await service.requestPermission(), isTrue);
    await service.openSystemSettings();

    expect(backend.openSettingsCalls, 1);
    expect(backend.initializeCalls, greaterThanOrEqualTo(1));
  });

  test('requestPermission trusts live permission when request fails', () async {
    final backend = _FakeReminderBackend()
      ..enabled = true
      ..permissionResult = false
      ..requestThrows = true;
    final service = ReminderService(backend);

    expect(await service.requestPermission(), isTrue);
  });

  test(
    'requestPermission stays denied when permission is not granted',
    () async {
      final backend = _FakeReminderBackend()
        ..enabled = false
        ..permissionResult = false;
      final service = ReminderService(backend);

      expect(await service.requestPermission(), isFalse);
    },
  );

  test(
    'permission check errors report not enabled instead of allowed',
    () async {
      final backend = _FakeReminderBackend()
        ..checkThrows = true
        ..permissionResult = false;
      final service = ReminderService(backend);

      expect(await service.notificationsEnabled(), isFalse);
      expect(await service.requestPermission(), isFalse);
    },
  );

  test('sendTest reports failure when notifications are disabled', () async {
    final backend = _FakeReminderBackend()..enabled = false;
    final service = ReminderService(backend);

    expect(await service.sendTest(), isFalse);
    expect(backend.shown, isEmpty);
  });
}
