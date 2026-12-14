import 'models.dart';

/// User preferences for local reminder notifications. Everything defaults to
/// off so a fresh install never posts notifications until the user opts in.
class ReminderSettings {
  const ReminderSettings({
    this.enabled = false,
    this.fastingEnabled = true,
    this.breakfastEnabled = false,
    this.breakfastMinutes = 8 * 60,
    this.lunchEnabled = false,
    this.lunchMinutes = 12 * 60,
    this.dinnerEnabled = false,
    this.dinnerMinutes = 18 * 60,
    this.weighInEnabled = false,
    this.weighInMinutes = 7 * 60 + 30,
    this.weeklyReviewEnabled = false,
    this.weeklyReviewWeekday = DateTime.sunday,
    this.weeklyReviewMinutes = 20 * 60,
  });

  /// Master switch. Individual toggles only take effect while this is true.
  final bool enabled;
  final bool fastingEnabled;
  final bool breakfastEnabled;
  final int breakfastMinutes;
  final bool lunchEnabled;
  final int lunchMinutes;
  final bool dinnerEnabled;
  final int dinnerMinutes;
  final bool weighInEnabled;
  final int weighInMinutes;
  final bool weeklyReviewEnabled;

  /// 1 = Monday … 7 = Sunday, matching [DateTime.weekday].
  final int weeklyReviewWeekday;
  final int weeklyReviewMinutes;

  static const defaults = ReminderSettings();

  factory ReminderSettings.fromSettings(Map<String, String> settings) {
    bool flag(String key, bool fallback) {
      final raw = settings[key];
      if (raw == null) return fallback;
      return raw == 'true';
    }

    int minutes(String key, int fallback) {
      final parsed = int.tryParse(settings[key] ?? '');
      if (parsed == null || parsed < 0 || parsed > 23 * 60 + 59) {
        return fallback;
      }
      return parsed;
    }

    int weekday(String key, int fallback) {
      final parsed = int.tryParse(settings[key] ?? '');
      if (parsed == null ||
          parsed < DateTime.monday ||
          parsed > DateTime.sunday) {
        return fallback;
      }
      return parsed;
    }

    const d = ReminderSettings.defaults;
    return ReminderSettings(
      enabled: flag(SettingsKeys.remindersEnabled, d.enabled),
      fastingEnabled: flag(SettingsKeys.reminderFasting, d.fastingEnabled),
      breakfastEnabled: flag(
        SettingsKeys.reminderBreakfastEnabled,
        d.breakfastEnabled,
      ),
      breakfastMinutes: minutes(
        SettingsKeys.reminderBreakfastMinutes,
        d.breakfastMinutes,
      ),
      lunchEnabled: flag(SettingsKeys.reminderLunchEnabled, d.lunchEnabled),
      lunchMinutes: minutes(SettingsKeys.reminderLunchMinutes, d.lunchMinutes),
      dinnerEnabled: flag(SettingsKeys.reminderDinnerEnabled, d.dinnerEnabled),
      dinnerMinutes: minutes(
        SettingsKeys.reminderDinnerMinutes,
        d.dinnerMinutes,
      ),
      weighInEnabled: flag(
        SettingsKeys.reminderWeighInEnabled,
        d.weighInEnabled,
      ),
      weighInMinutes: minutes(
        SettingsKeys.reminderWeighInMinutes,
        d.weighInMinutes,
      ),
      weeklyReviewEnabled: flag(
        SettingsKeys.reminderWeeklyEnabled,
        d.weeklyReviewEnabled,
      ),
      weeklyReviewWeekday: weekday(
        SettingsKeys.reminderWeeklyWeekday,
        d.weeklyReviewWeekday,
      ),
      weeklyReviewMinutes: minutes(
        SettingsKeys.reminderWeeklyMinutes,
        d.weeklyReviewMinutes,
      ),
    );
  }

  ReminderSettings copyWith({
    bool? enabled,
    bool? fastingEnabled,
    bool? breakfastEnabled,
    int? breakfastMinutes,
    bool? lunchEnabled,
    int? lunchMinutes,
    bool? dinnerEnabled,
    int? dinnerMinutes,
    bool? weighInEnabled,
    int? weighInMinutes,
    bool? weeklyReviewEnabled,
    int? weeklyReviewWeekday,
    int? weeklyReviewMinutes,
  }) {
    return ReminderSettings(
      enabled: enabled ?? this.enabled,
      fastingEnabled: fastingEnabled ?? this.fastingEnabled,
      breakfastEnabled: breakfastEnabled ?? this.breakfastEnabled,
      breakfastMinutes: breakfastMinutes ?? this.breakfastMinutes,
      lunchEnabled: lunchEnabled ?? this.lunchEnabled,
      lunchMinutes: lunchMinutes ?? this.lunchMinutes,
      dinnerEnabled: dinnerEnabled ?? this.dinnerEnabled,
      dinnerMinutes: dinnerMinutes ?? this.dinnerMinutes,
      weighInEnabled: weighInEnabled ?? this.weighInEnabled,
      weighInMinutes: weighInMinutes ?? this.weighInMinutes,
      weeklyReviewEnabled: weeklyReviewEnabled ?? this.weeklyReviewEnabled,
      weeklyReviewWeekday: weeklyReviewWeekday ?? this.weeklyReviewWeekday,
      weeklyReviewMinutes: weeklyReviewMinutes ?? this.weeklyReviewMinutes,
    );
  }

  /// Stable key for the active schedule. Settings changes unrelated to
  /// reminders (AI copy cache, backup timestamps…) keep this unchanged so the
  /// scheduler does not cancel and re-post alarms needlessly.
  String get scheduleSignature => [
    enabled,
    fastingEnabled,
    breakfastEnabled,
    breakfastMinutes,
    lunchEnabled,
    lunchMinutes,
    dinnerEnabled,
    dinnerMinutes,
    weighInEnabled,
    weighInMinutes,
    weeklyReviewEnabled,
    weeklyReviewWeekday,
    weeklyReviewMinutes,
  ].join('|');

  /// Short description shown under the settings tile.
  String get summary {
    if (!enabled) return '已关闭 · 断食、三餐、称重与周复盘';
    final parts = <String>[
      if (fastingEnabled) '断食窗口',
      if (breakfastEnabled) '早餐',
      if (lunchEnabled) '午餐',
      if (dinnerEnabled) '晚餐',
      if (weighInEnabled) '称重',
      if (weeklyReviewEnabled) '周复盘',
    ];
    if (parts.isEmpty) return '已开启 · 尚未选择提醒项';
    return '已开启 · ${parts.join('、')}';
  }

  /// Keys that make up this schedule, for saving individual fields.
  static String encodeMinutes(int minutes) => minutes.clamp(0, 1439).toString();
}

/// Settings-key diff between two schedules, so a toggle writes only what
/// actually changed.
Map<String, String> reminderSettingsDiff(
  ReminderSettings from,
  ReminderSettings to,
) {
  final out = <String, String>{};
  void flag(String key, bool a, bool b) {
    if (a != b) out[key] = b.toString();
  }

  void clock(String key, int a, int b) {
    if (a != b) out[key] = b.clamp(0, 23 * 60 + 59).toString();
  }

  flag(SettingsKeys.remindersEnabled, from.enabled, to.enabled);
  flag(SettingsKeys.reminderFasting, from.fastingEnabled, to.fastingEnabled);
  flag(
    SettingsKeys.reminderBreakfastEnabled,
    from.breakfastEnabled,
    to.breakfastEnabled,
  );
  clock(
    SettingsKeys.reminderBreakfastMinutes,
    from.breakfastMinutes,
    to.breakfastMinutes,
  );
  flag(SettingsKeys.reminderLunchEnabled, from.lunchEnabled, to.lunchEnabled);
  clock(SettingsKeys.reminderLunchMinutes, from.lunchMinutes, to.lunchMinutes);
  flag(
    SettingsKeys.reminderDinnerEnabled,
    from.dinnerEnabled,
    to.dinnerEnabled,
  );
  clock(
    SettingsKeys.reminderDinnerMinutes,
    from.dinnerMinutes,
    to.dinnerMinutes,
  );
  flag(
    SettingsKeys.reminderWeighInEnabled,
    from.weighInEnabled,
    to.weighInEnabled,
  );
  clock(
    SettingsKeys.reminderWeighInMinutes,
    from.weighInMinutes,
    to.weighInMinutes,
  );
  flag(
    SettingsKeys.reminderWeeklyEnabled,
    from.weeklyReviewEnabled,
    to.weeklyReviewEnabled,
  );
  if (from.weeklyReviewWeekday != to.weeklyReviewWeekday) {
    out[SettingsKeys.reminderWeeklyWeekday] = to.weeklyReviewWeekday
        .clamp(DateTime.monday, DateTime.sunday)
        .toString();
  }
  clock(
    SettingsKeys.reminderWeeklyMinutes,
    from.weeklyReviewMinutes,
    to.weeklyReviewMinutes,
  );
  return out;
}

enum ReminderKind {
  breakfast,
  lunch,
  dinner,
  weighIn,
  weeklyReview,
  fastingStart,
  fastingEnd,
}

/// Fixed notification ids so cancelling one reminder never touches another.
abstract final class ReminderIds {
  static const breakfast = 3101;
  static const lunch = 3102;
  static const dinner = 3103;
  static const weighIn = 3104;
  static const weeklyReview = 3105;
  static const fastingStart = 3106;
  static const fastingEnd = 3107;

  static const all = [
    breakfast,
    lunch,
    dinner,
    weighIn,
    weeklyReview,
    fastingStart,
    fastingEnd,
  ];
}

class ScheduledReminder {
  const ScheduledReminder({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    required this.hour,
    required this.minute,
    this.weekday,
  });

  final int id;
  final ReminderKind kind;
  final String title;
  final String body;
  final int hour;
  final int minute;

  /// Null means every day; otherwise 1 (Monday) – 7 (Sunday).
  final int? weekday;

  @override
  bool operator ==(Object other) =>
      other is ScheduledReminder &&
      other.id == id &&
      other.kind == kind &&
      other.title == title &&
      other.body == body &&
      other.hour == hour &&
      other.minute == minute &&
      other.weekday == weekday;

  @override
  int get hashCode => Object.hash(id, kind, title, body, hour, minute, weekday);

  @override
  String toString() =>
      '$kind@$hour:$minute${weekday == null ? '' : ' w$weekday'}';
}

String formatReminderClock(int minutes) {
  final safe = minutes.clamp(0, 23 * 60 + 59);
  final hour = (safe ~/ 60).toString().padLeft(2, '0');
  final minute = (safe % 60).toString().padLeft(2, '0');
  return '$hour:$minute';
}

String reminderWeekdayLabel(int weekday) =>
    const ['周一', '周二', '周三', '周四', '周五', '周六', '周日'][weekday - 1];

/// Builds the full list of reminders that should be scheduled right now.
///
/// Fasting reminders follow the current fasting plan and disappear when the
/// plan is disabled; every other reminder is independent of the plan.
List<ScheduledReminder> buildReminderSchedule({
  required ReminderSettings settings,
  required FastingPlan fastingPlan,
}) {
  if (!settings.enabled) return const [];

  final results = <ScheduledReminder>[];

  void addDaily(
    ReminderKind kind,
    int id,
    int minutes,
    String title,
    String body,
  ) {
    results.add(
      ScheduledReminder(
        id: id,
        kind: kind,
        title: title,
        body: body,
        hour: minutes ~/ 60,
        minute: minutes % 60,
      ),
    );
  }

  if (settings.fastingEnabled && fastingPlan.enabled) {
    final hours = 24 - (fastingPlan.endHour - fastingPlan.startHour);
    addDaily(
      ReminderKind.fastingStart,
      ReminderIds.fastingStart,
      fastingPlan.startHour * 60,
      '进食窗口开始',
      '现在可以开始进食了 · 每天 ${_hh(fastingPlan.startHour)}–'
          '${_hh(fastingPlan.endHour)}（断食 $hours 小时）',
    );
    addDaily(
      ReminderKind.fastingEnd,
      ReminderIds.fastingEnd,
      fastingPlan.endHour * 60,
      '进食窗口即将结束',
      '今天的进食窗口到此结束，记得记录最后一餐。',
    );
  }

  if (settings.breakfastEnabled) {
    addDaily(
      ReminderKind.breakfast,
      ReminderIds.breakfast,
      settings.breakfastMinutes,
      '早餐时间',
      '记下早餐，给今天的热量预算开个好头。',
    );
  }
  if (settings.lunchEnabled) {
    addDaily(
      ReminderKind.lunch,
      ReminderIds.lunch,
      settings.lunchMinutes,
      '午餐时间',
      '记下这一餐，看看今天还剩多少热量。',
    );
  }
  if (settings.dinnerEnabled) {
    addDaily(
      ReminderKind.dinner,
      ReminderIds.dinner,
      settings.dinnerMinutes,
      '晚餐时间',
      '别忘了记录晚餐，睡前再看今天的缺口。',
    );
  }
  if (settings.weighInEnabled) {
    addDaily(
      ReminderKind.weighIn,
      ReminderIds.weighIn,
      settings.weighInMinutes,
      '每日称重',
      '在相近时间称重，趋势会更可靠。',
    );
  }
  if (settings.weeklyReviewEnabled) {
    results.add(
      ScheduledReminder(
        id: ReminderIds.weeklyReview,
        kind: ReminderKind.weeklyReview,
        title: '本周复盘',
        body: '看看这一周的缺口和体重变化，为下周定个小目标。',
        hour: settings.weeklyReviewMinutes ~/ 60,
        minute: settings.weeklyReviewMinutes % 60,
        weekday: settings.weeklyReviewWeekday,
      ),
    );
  }

  results.sort((a, b) => a.id.compareTo(b.id));
  return results;
}

String _hh(int hour) => '${hour.toString().padLeft(2, '0')}:00';
