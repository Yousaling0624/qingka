import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/reminders.dart';

void main() {
  group('ReminderSettings', () {
    test('defaults keep every reminder off', () {
      const d = ReminderSettings.defaults;
      expect(d.enabled, isFalse);
      expect(d.fastingEnabled, isTrue);
      expect(d.breakfastEnabled, isFalse);
      expect(d.breakfastMinutes, 8 * 60);
      expect(d.lunchMinutes, 12 * 60);
      expect(d.dinnerMinutes, 18 * 60);
      expect(d.weighInMinutes, 7 * 60 + 30);
      expect(d.weeklyReviewWeekday, DateTime.sunday);
      expect(d.weeklyReviewMinutes, 20 * 60);
      expect(d.summary, '已关闭 · 断食、三餐、称重与周复盘');
    });

    test('parses persisted settings and falls back on invalid values', () {
      final parsed = ReminderSettings.fromSettings({
        SettingsKeys.remindersEnabled: 'true',
        SettingsKeys.reminderFasting: 'false',
        SettingsKeys.reminderBreakfastEnabled: 'true',
        SettingsKeys.reminderBreakfastMinutes: '390',
        SettingsKeys.reminderLunchMinutes: 'not-a-number',
        SettingsKeys.reminderDinnerMinutes: '2000',
        SettingsKeys.reminderWeighInEnabled: 'true',
        SettingsKeys.reminderWeeklyEnabled: 'true',
        SettingsKeys.reminderWeeklyWeekday: '9',
        SettingsKeys.reminderWeeklyMinutes: '-5',
      });

      expect(parsed.enabled, isTrue);
      expect(parsed.fastingEnabled, isFalse);
      expect(parsed.breakfastEnabled, isTrue);
      expect(parsed.breakfastMinutes, 390);
      expect(parsed.lunchMinutes, 12 * 60);
      expect(parsed.dinnerMinutes, 18 * 60);
      expect(parsed.weighInEnabled, isTrue);
      expect(parsed.weeklyReviewEnabled, isTrue);
      expect(parsed.weeklyReviewWeekday, DateTime.sunday);
      expect(parsed.weeklyReviewMinutes, 20 * 60);
      expect(parsed.summary, '已开启 · 早餐、称重、周复盘');
    });

    test('summary handles an enabled master with nothing selected', () {
      const settings = ReminderSettings(enabled: true, fastingEnabled: false);
      expect(settings.summary, '已开启 · 尚未选择提醒项');
    });

    test('scheduleSignature changes with schedule fields only', () {
      const base = ReminderSettings(enabled: true);
      expect(
        base.copyWith(breakfastMinutes: 7 * 60).scheduleSignature,
        isNot(base.scheduleSignature),
      );
      expect(
        base.copyWith(weeklyReviewWeekday: DateTime.monday).scheduleSignature,
        isNot(base.scheduleSignature),
      );
      expect(
        const ReminderSettings(enabled: true).scheduleSignature,
        base.scheduleSignature,
      );
    });

    test('diff returns only the changed settings keys', () {
      const from = ReminderSettings(enabled: true);
      final to = from.copyWith(
        breakfastEnabled: true,
        breakfastMinutes: 7 * 60 + 15,
        weeklyReviewWeekday: DateTime.friday,
      );

      expect(reminderSettingsDiff(from, to), {
        SettingsKeys.reminderBreakfastEnabled: 'true',
        SettingsKeys.reminderBreakfastMinutes: '435',
        SettingsKeys.reminderWeeklyWeekday: '5',
      });
      expect(reminderSettingsDiff(from, from), isEmpty);
    });
  });

  group('format helpers', () {
    test('formatReminderClock formats and clamps minutes', () {
      expect(formatReminderClock(0), '00:00');
      expect(formatReminderClock(7 * 60 + 5), '07:05');
      expect(formatReminderClock(23 * 60 + 59), '23:59');
      expect(formatReminderClock(-10), '00:00');
      expect(formatReminderClock(5000), '23:59');
    });

    test('reminderWeekdayLabel maps 1..7 to Chinese weekdays', () {
      expect(reminderWeekdayLabel(DateTime.monday), '周一');
      expect(reminderWeekdayLabel(DateTime.sunday), '周日');
    });
  });

  group('buildReminderSchedule', () {
    const plan = FastingPlan(
      enabled: true,
      startHour: 12,
      endHour: 20,
      protocol: '16:8',
    );

    test('master toggle off returns an empty schedule', () {
      expect(
        buildReminderSchedule(
          settings: ReminderSettings.defaults.copyWith(
            breakfastEnabled: true,
            weeklyReviewEnabled: true,
          ),
          fastingPlan: plan,
        ),
        isEmpty,
      );
    });

    test('builds enabled reminders sorted by notification id', () {
      const settings = ReminderSettings(
        enabled: true,
        breakfastEnabled: true,
        breakfastMinutes: 7 * 60 + 30,
        lunchEnabled: true,
        dinnerEnabled: true,
        weighInEnabled: true,
        weeklyReviewEnabled: true,
        weeklyReviewWeekday: DateTime.saturday,
        weeklyReviewMinutes: 9 * 60 + 15,
      );

      final schedule = buildReminderSchedule(
        settings: settings,
        fastingPlan: plan,
      );

      expect(schedule.map((r) => r.id), [
        ReminderIds.breakfast,
        ReminderIds.lunch,
        ReminderIds.dinner,
        ReminderIds.weighIn,
        ReminderIds.weeklyReview,
        ReminderIds.fastingStart,
        ReminderIds.fastingEnd,
      ]);
      final breakfast = schedule.first;
      expect(breakfast.hour, 7);
      expect(breakfast.minute, 30);
      expect(breakfast.weekday, isNull);

      final weekly = schedule.firstWhere(
        (r) => r.id == ReminderIds.weeklyReview,
      );
      expect(weekly.weekday, DateTime.saturday);
      expect(weekly.hour, 9);
      expect(weekly.minute, 15);

      final fastingStart = schedule.firstWhere(
        (r) => r.id == ReminderIds.fastingStart,
      );
      expect(fastingStart.hour, 12);
      expect(fastingStart.body, contains('12:00–20:00'));
      expect(fastingStart.body, contains('断食 16 小时'));

      final fastingEnd = schedule.firstWhere(
        (r) => r.id == ReminderIds.fastingEnd,
      );
      expect(fastingEnd.hour, 20);
    });

    test('fasting reminders disappear when the fasting plan is disabled', () {
      final schedule = buildReminderSchedule(
        settings: const ReminderSettings(enabled: true),
        fastingPlan: const FastingPlan(
          enabled: false,
          startHour: 12,
          endHour: 20,
          protocol: '16:8',
        ),
      );
      expect(schedule, isEmpty);
    });

    test('fasting reminder toggle off skips only the fasting window', () {
      final schedule = buildReminderSchedule(
        settings: const ReminderSettings(
          enabled: true,
          fastingEnabled: false,
          weighInEnabled: true,
        ),
        fastingPlan: plan,
      );
      expect(schedule.map((r) => r.kind), [ReminderKind.weighIn]);
    });
  });
}
