import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../db/app_database.dart';
import '../models/models.dart';
import '../models/reminders.dart';

/// Persistence seam for reminder settings so the reminders screen can be
/// tested without a database.
abstract class ReminderSettingsStore {
  Future<void> save(Map<String, String> changes);
}

class DbReminderSettingsStore implements ReminderSettingsStore {
  const DbReminderSettingsStore(this._db);

  final AppDatabase _db;

  @override
  Future<void> save(Map<String, String> changes) => _db.setSettings(changes);
}

/// Platform seam over local notifications so widgets and services can be
/// tested with an in-memory fake.
abstract class ReminderBackend {
  Future<void> initialize();

  /// Whether the OS currently allows this app to post notifications.
  Future<bool> notificationsEnabled();

  /// Asks the OS for notification permission. Returns whether it was granted.
  Future<bool> requestPermission();

  Future<void> openSystemSettings();

  Future<void> cancel(int id);

  Future<void> scheduleDaily(ScheduledReminder reminder);

  Future<void> scheduleWeekly(ScheduledReminder reminder);

  Future<void> showNow(ScheduledReminder reminder);
}

class ReminderSyncResult {
  const ReminderSyncResult.success() : ok = true, message = null;

  const ReminderSyncResult.failure(this.message) : ok = false;

  final bool ok;
  final String? message;
}

/// Reads the device's IANA time zone name from Android so scheduled reminders
/// line up with the system clock (including DST) without another plugin.
class PlatformTimezoneChannel {
  const PlatformTimezoneChannel();

  static const _channel = MethodChannel('qingka/platform');

  Future<String?> localTimezoneName() async {
    try {
      return await _channel.invokeMethod<String>('localTimezone');
    } on MissingPluginException {
      return null;
    } catch (e) {
      debugPrint('localTimezone failed: $e');
      return null;
    }
  }
}

class LocalNotificationBackend implements ReminderBackend {
  LocalNotificationBackend({
    FlutterLocalNotificationsPlugin? plugin,
    this.timezoneChannel = const PlatformTimezoneChannel(),
    DateTime Function()? clock,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
       _clock = clock ?? DateTime.now;

  static const channelId = 'qingka_reminders';
  static const channelName = '轻卡提醒';
  static const channelDescription = '断食窗口、三餐、称重与周复盘提醒';
  static const iconName = 'ic_stat_qingka';

  final FlutterLocalNotificationsPlugin _plugin;
  final PlatformTimezoneChannel timezoneChannel;
  final DateTime Function() _clock;
  bool _initialized = false;
  bool _timezoneReady = false;

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDescription,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    ),
  );

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    await _ensureTimezone();
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings(iconName),
      ),
    );
    _initialized = true;
  }

  Future<void> _ensureTimezone() async {
    if (_timezoneReady) return;
    tzdata.initializeTimeZones();
    final name = await timezoneChannel.localTimezoneName();
    if (name != null && tz.timeZoneDatabase.locations.containsKey(name)) {
      tz.setLocalLocation(tz.getLocation(name));
    } else {
      // Fall back to any location that currently shares the device's offset.
      final offset = _clock().timeZoneOffset.inMilliseconds;
      for (final location in tz.timeZoneDatabase.locations.values) {
        if (location.currentTimeZone.offset.inMilliseconds == offset) {
          tz.setLocalLocation(location);
          break;
        }
      }
    }
    _timezoneReady = true;
  }

  @override
  Future<bool> notificationsEnabled() async {
    final android = _android;
    if (android == null) return true;
    return await android.areNotificationsEnabled() ?? true;
  }

  @override
  Future<bool> requestPermission() async {
    final android = _android;
    if (android == null) return true;
    return await android.requestNotificationsPermission() ?? true;
  }

  @override
  Future<void> openSystemSettings() async {
    final android = _android;
    if (android == null) return;
    await android.openAppNotificationSettings();
  }

  @override
  Future<void> cancel(int id) async {
    await _plugin.cancel(id: id);
  }

  @override
  Future<void> scheduleDaily(ScheduledReminder reminder) async {
    final now = tz.TZDateTime.from(_clock(), tz.local);
    var next = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      reminder.hour,
      reminder.minute,
    );
    if (!next.isAfter(now)) {
      next = next.add(const Duration(days: 1));
    }
    await _plugin.zonedSchedule(
      id: reminder.id,
      title: reminder.title,
      body: reminder.body,
      scheduledDate: next,
      notificationDetails: _details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  @override
  Future<void> scheduleWeekly(ScheduledReminder reminder) async {
    final now = tz.TZDateTime.from(_clock(), tz.local);
    var next = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      reminder.hour,
      reminder.minute,
    );
    final targetWeekday = reminder.weekday ?? DateTime.monday;
    while (next.weekday != targetWeekday || !next.isAfter(now)) {
      // Step a calendar day at a time so DST transitions keep the hour.
      next = tz.TZDateTime(
        tz.local,
        next.year,
        next.month,
        next.day + 1,
        reminder.hour,
        reminder.minute,
      );
    }
    await _plugin.zonedSchedule(
      id: reminder.id,
      title: reminder.title,
      body: reminder.body,
      scheduledDate: next,
      notificationDetails: _details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
    );
  }

  @override
  Future<void> showNow(ScheduledReminder reminder) async {
    await _plugin.show(
      id: reminder.id,
      title: reminder.title,
      body: reminder.body,
      notificationDetails: _details,
    );
  }
}

/// Owns reminder scheduling. Stateless across restarts: the full schedule is
/// always rebuilt from persisted settings.
class ReminderService {
  ReminderService(this._backend);

  final ReminderBackend _backend;
  bool _initialized = false;

  static const testReminderId = 3199;

  static const testReminder = ScheduledReminder(
    id: testReminderId,
    kind: ReminderKind.weeklyReview,
    title: '轻卡提醒',
    body: '提醒已开启，到点会像这样通知你。',
    hour: 20,
    minute: 0,
  );

  Future<void> initialize() async {
    if (_initialized) return;
    await _backend.initialize();
    _initialized = true;
  }

  /// Cancels every reminder this app owns and reschedules the ones that are
  /// currently enabled. Failures are logged and returned rather than thrown,
  /// so a missing platform plugin cannot break the rest of the app.
  Future<ReminderSyncResult> sync({
    required ReminderSettings settings,
    required FastingPlan fastingPlan,
  }) async {
    try {
      await initialize();
      for (final id in ReminderIds.all) {
        await _backend.cancel(id);
      }
      final reminders = buildReminderSchedule(
        settings: settings,
        fastingPlan: fastingPlan,
      );
      for (final reminder in reminders) {
        if (reminder.weekday == null) {
          await _backend.scheduleDaily(reminder);
        } else {
          await _backend.scheduleWeekly(reminder);
        }
      }
      return const ReminderSyncResult.success();
    } catch (e) {
      debugPrint('ReminderService.sync failed: $e');
      return const ReminderSyncResult.failure(
        '提醒设置已保存，但系统提醒调度失败，请检查通知权限或稍后重试。',
      );
    }
  }

  /// Initialization failures (for example a missing notification icon in a
  /// shrunk build) must not block checking or requesting OS permission.
  Future<void> _initializeQuietly() async {
    try {
      await initialize();
    } catch (e) {
      debugPrint('ReminderService.initialize failed: $e');
    }
  }

  Future<bool> notificationsEnabled() async {
    await _initializeQuietly();
    try {
      return await _backend.notificationsEnabled();
    } catch (e) {
      debugPrint('ReminderService.notificationsEnabled failed: $e');
      return false;
    }
  }

  Future<bool> requestPermission() async {
    await _initializeQuietly();
    try {
      if (await _backend.requestPermission()) return true;
    } catch (e) {
      debugPrint('ReminderService.requestPermission failed: $e');
    }
    // Some ROMs report a failed request even when the user already enabled
    // notifications in system settings; trust the live OS permission state.
    try {
      return await _backend.notificationsEnabled();
    } catch (e) {
      debugPrint('ReminderService.notificationsEnabled failed: $e');
      return false;
    }
  }

  Future<void> openSystemSettings() async {
    await _initializeQuietly();
    try {
      await _backend.openSystemSettings();
    } catch (e) {
      debugPrint('ReminderService.openSystemSettings failed: $e');
    }
  }

  Future<bool> sendTest() async {
    try {
      await initialize();
      if (!await _backend.notificationsEnabled()) return false;
      await _backend.showNow(testReminder);
      return true;
    } catch (e) {
      debugPrint('ReminderService.sendTest failed: $e');
      return false;
    }
  }
}
