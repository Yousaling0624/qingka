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
  int openSettingsCalls = 0;

  @override
  Future<void> initialize() async {
    initializeCalls++;
  }

  @override
  Future<bool> notificationsEnabled() async => enabled;

  @override
  Future<bool> requestPermission() async => permissionResult;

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

const _plan = FastingPlan(
  enabled: true,
  startHour: 12,
  endHour: 20,
  protocol: '16:8',
);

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

  test('sync swallows backend errors instead of throwing', () async {
    final backend = _FakeReminderBackend()..failSync = true;
    final service = ReminderService(backend);

    await expectLater(
      service.sync(
        settings: const ReminderSettings(enabled: true, lunchEnabled: true),
        fastingPlan: _plan,
      ),
      completes,
    );
    expect(backend.daily, isEmpty);
  });

  test('initialize runs once and permission helpers use the backend', () async {
    final backend = _FakeReminderBackend()..permissionResult = false;
    final service = ReminderService(backend);

    expect(await service.notificationsEnabled(), isTrue);
    expect(await service.requestPermission(), isFalse);
    await service.openSystemSettings();
    expect(await service.sendTest(), isTrue);

    expect(backend.initializeCalls, 1);
    expect(backend.openSettingsCalls, 1);
    expect(backend.shown.single, ReminderService.testReminder);
  });
}
