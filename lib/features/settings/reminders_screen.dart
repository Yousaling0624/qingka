import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/reminders.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

class RemindersScreen extends ConsumerStatefulWidget {
  const RemindersScreen({super.key});

  @override
  ConsumerState<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends ConsumerState<RemindersScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // The user may have granted notification permission in system settings.
    ref.invalidate(reminderPermissionProvider);
  }

  Future<void> _save(ReminderSettings next) async {
    final current = ref.read(reminderSettingsProvider);
    final changes = reminderSettingsDiff(current, next);
    if (changes.isEmpty) return;
    try {
      await ref.read(reminderSettingsStoreProvider).save(changes);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '保存提醒设置失败：$e', error: true);
    }
  }

  Future<void> _toggleMaster(bool value) async {
    if (value) {
      final service = ref.read(reminderServiceProvider);
      // Read the live OS state first: permission may have been granted in
      // system settings after this page loaded.
      final alreadyAllowed = await service.notificationsEnabled();
      if (!mounted) return;
      var granted = alreadyAllowed;
      if (!alreadyAllowed) {
        granted = await service.requestPermission();
        if (!mounted) return;
      }
      ref.invalidate(reminderPermissionProvider);
      if (!granted) {
        showAppSnack(context, '系统通知权限未开启，无法启用提醒', error: true);
        return;
      }
    }
    await _save(ref.read(reminderSettingsProvider).copyWith(enabled: value));
  }

  Future<void> _pickTime({
    required String title,
    required int currentMinutes,
    required ReminderSettings Function(ReminderSettings current, int minutes)
    apply,
  }) async {
    final picked = await _showTimeSheet(
      context,
      title: title,
      initialMinutes: currentMinutes,
    );
    if (picked == null || !mounted) return;
    await _save(apply(ref.read(reminderSettingsProvider), picked));
  }

  Future<void> _sendTest() async {
    final ok = await ref.read(reminderServiceProvider).sendTest();
    if (!mounted) return;
    if (ok) {
      showAppSnack(context, '已发送测试提醒');
    } else {
      showAppSnack(context, '发送失败，请检查系统通知权限', error: true);
    }
  }

  void _retrySync() {
    unawaited(
      ref
          .read(reminderSyncProvider.notifier)
          .sync(
            settings: ref.read(reminderSettingsProvider),
            fastingPlan: ref.read(fastingPlanProvider),
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final settings = ref.watch(reminderSettingsProvider);
    final plan = ref.watch(fastingPlanProvider);
    final permission = ref.watch(reminderPermissionProvider);
    final syncState = ref.watch(reminderSyncProvider);
    final denied = permission.value == false;

    return AppDetailScaffold(
      title: '提醒',
      subtitle: '本地通知 · 不联网',
      children: [
        BentoCard(
          color: t.accentSoft,
          child: Row(
            children: [
              Container(
                width: t.space.xxl + t.space.sm,
                height: t.space.xxl + t.space.sm,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.card,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.notifications_active_rounded,
                  size: 22,
                  color: t.accentStrong,
                ),
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('启用提醒', style: t.text.bodyStrong),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      settings.enabled
                          ? '已开启，按下方时间发送本地通知'
                          : '默认关闭，开启后按下方设置发送通知',
                      style: t.text.caption,
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              FeatureSwitch(
                key: const Key('reminder-master-switch'),
                value: settings.enabled,
                color: t.accentStrong,
                onChanged: _toggleMaster,
              ),
            ],
          ),
        ),
        if (denied) ...[
          SizedBox(height: t.space.md),
          InlineNotice(
            message: settings.enabled
                ? '系统通知权限未开启，提醒不会弹出。'
                : '系统通知权限未开启，开启提醒前请先允许通知。',
            icon: Icons.notifications_off_outlined,
            color: t.warningStrong,
            action: TextButton(
              onPressed: () =>
                  ref.read(reminderServiceProvider).openSystemSettings(),
              child: const Text('去设置'),
            ),
          ),
        ],
        if (syncState.error != null) ...[
          SizedBox(height: t.space.md),
          InlineNotice(
            message: syncState.error!,
            icon: Icons.notifications_paused_outlined,
            color: t.warningStrong,
            action: TextButton(
              onPressed: syncState.syncing ? null : _retrySync,
              child: const Text('重试'),
            ),
          ),
        ],
        SizedBox(height: t.space.xl),
        const AppSectionTitle(title: '轻断食'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.timelapse_rounded,
              iconColor: t.featureFasting,
              title: '断食窗口提醒',
              subtitle: plan.enabled
                  ? '开始与结束各提醒一次 · ${formatHour(plan.startHour)}–'
                        '${formatHour(plan.endHour)}'
                  : '轻断食已关闭，开启轻断食后才会生效',
              onTap: () => context.push('/settings/fasting'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FeatureSwitch(
                    key: const Key('reminder-fasting-switch'),
                    value: settings.fastingEnabled,
                    color: t.featureFasting,
                    onChanged: (value) => _save(
                      ref
                          .read(reminderSettingsProvider)
                          .copyWith(fastingEnabled: value),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.xl),
        const AppSectionTitle(title: '三餐与称重'),
        SettingsGroup(
          children: [
            _ReminderTile(
              switchKey: const Key('reminder-breakfast-switch'),
              icon: Icons.free_breakfast_rounded,
              iconColor: t.accentStrong,
              title: '早餐提醒',
              subtitle: '记下早餐，给今天的热量预算开个好头',
              timeLabel: formatReminderClock(settings.breakfastMinutes),
              value: settings.breakfastEnabled,
              color: t.accentStrong,
              onToggle: (value) => _save(
                ref
                    .read(reminderSettingsProvider)
                    .copyWith(breakfastEnabled: value),
              ),
              onPickTime: () => _pickTime(
                title: '早餐提醒时间',
                currentMinutes: settings.breakfastMinutes,
                apply: (current, minutes) =>
                    current.copyWith(breakfastMinutes: minutes),
              ),
            ),
            _ReminderTile(
              switchKey: const Key('reminder-lunch-switch'),
              icon: Icons.lunch_dining_rounded,
              iconColor: t.accentStrong,
              title: '午餐提醒',
              subtitle: '记下这一餐，看看今天还剩多少热量',
              timeLabel: formatReminderClock(settings.lunchMinutes),
              value: settings.lunchEnabled,
              color: t.accentStrong,
              onToggle: (value) => _save(
                ref
                    .read(reminderSettingsProvider)
                    .copyWith(lunchEnabled: value),
              ),
              onPickTime: () => _pickTime(
                title: '午餐提醒时间',
                currentMinutes: settings.lunchMinutes,
                apply: (current, minutes) =>
                    current.copyWith(lunchMinutes: minutes),
              ),
            ),
            _ReminderTile(
              switchKey: const Key('reminder-dinner-switch'),
              icon: Icons.dinner_dining_rounded,
              iconColor: t.accentStrong,
              title: '晚餐提醒',
              subtitle: '别忘了记录晚餐，睡前再看今天的缺口',
              timeLabel: formatReminderClock(settings.dinnerMinutes),
              value: settings.dinnerEnabled,
              color: t.accentStrong,
              onToggle: (value) => _save(
                ref
                    .read(reminderSettingsProvider)
                    .copyWith(dinnerEnabled: value),
              ),
              onPickTime: () => _pickTime(
                title: '晚餐提醒时间',
                currentMinutes: settings.dinnerMinutes,
                apply: (current, minutes) =>
                    current.copyWith(dinnerMinutes: minutes),
              ),
            ),
            _ReminderTile(
              switchKey: const Key('reminder-weigh-switch'),
              icon: Icons.monitor_weight_rounded,
              iconColor: t.featureHealth,
              title: '每日称重',
              subtitle: '在相近时间称重，趋势会更可靠',
              timeLabel: formatReminderClock(settings.weighInMinutes),
              value: settings.weighInEnabled,
              color: t.featureHealth,
              onToggle: (value) => _save(
                ref
                    .read(reminderSettingsProvider)
                    .copyWith(weighInEnabled: value),
              ),
              onPickTime: () => _pickTime(
                title: '称重提醒时间',
                currentMinutes: settings.weighInMinutes,
                apply: (current, minutes) =>
                    current.copyWith(weighInMinutes: minutes),
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.xl),
        const AppSectionTitle(title: '周复盘'),
        SettingsGroup(
          children: [
            _ReminderTile(
              switchKey: const Key('reminder-weekly-switch'),
              icon: Icons.event_note_rounded,
              iconColor: t.featureAi,
              title: '每周复盘',
              subtitle:
                  '${reminderWeekdayLabel(settings.weeklyReviewWeekday)} · '
                  '回顾本周缺口与体重变化',
              timeLabel: formatReminderClock(settings.weeklyReviewMinutes),
              value: settings.weeklyReviewEnabled,
              color: t.featureAi,
              onToggle: (value) => _save(
                ref
                    .read(reminderSettingsProvider)
                    .copyWith(weeklyReviewEnabled: value),
              ),
              onPickTime: () => _pickTime(
                title: '周复盘提醒时间',
                currentMinutes: settings.weeklyReviewMinutes,
                apply: (current, minutes) =>
                    current.copyWith(weeklyReviewMinutes: minutes),
              ),
            ),
          ],
        ),
        if (settings.weeklyReviewEnabled) ...[
          SizedBox(height: t.space.md),
          BentoCard(
            padding: EdgeInsets.all(t.space.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('复盘日', style: t.text.caption),
                SizedBox(height: t.space.sm),
                AppSegmentedControl<int>(
                  values: const [
                    DateTime.monday,
                    DateTime.tuesday,
                    DateTime.wednesday,
                    DateTime.thursday,
                    DateTime.friday,
                    DateTime.saturday,
                    DateTime.sunday,
                  ],
                  selected: settings.weeklyReviewWeekday,
                  labelOf: reminderWeekdayLabel,
                  onChanged: (weekday) => _save(
                    ref
                        .read(reminderSettingsProvider)
                        .copyWith(weeklyReviewWeekday: weekday),
                  ),
                ),
                SizedBox(height: t.space.md),
                NestedTile(
                  title: '提醒时间',
                  subtitle:
                      '每周${reminderWeekdayLabel(settings.weeklyReviewWeekday).substring(1)} ${formatReminderClock(settings.weeklyReviewMinutes)}',
                  trailing: Text(
                    formatReminderClock(settings.weeklyReviewMinutes),
                    style: t.text.body,
                  ),
                  onTap: () => _pickTime(
                    title: '周复盘提醒时间',
                    currentMinutes: settings.weeklyReviewMinutes,
                    apply: (current, minutes) =>
                        current.copyWith(weeklyReviewMinutes: minutes),
                  ),
                ),
              ],
            ),
          ),
        ],
        SizedBox(height: t.space.xl),
        const AppSectionTitle(title: '测试'),
        BentoCard(
          padding: EdgeInsets.all(t.space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('调整后可以发一条测试通知，确认系统能正常弹出提醒。', style: t.text.caption),
              SizedBox(height: t.space.md),
              PillButton(
                label: '发送测试提醒',
                icon: Icons.notifications_active_outlined,
                expand: true,
                onPressed: _sendTest,
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.lg),
        Text(
          '提醒由系统本地调度，不联网也不上传数据；重启手机后会自动恢复。\n'
          '系统省电策略可能让提醒晚几分钟到达。',
          textAlign: TextAlign.center,
          style: t.text.caption.copyWith(height: 1.6),
        ),
      ],
    );
  }
}

class _ReminderTile extends StatelessWidget {
  const _ReminderTile({
    required this.switchKey,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.timeLabel,
    required this.value,
    required this.color,
    required this.onToggle,
    required this.onPickTime,
  });

  final Key switchKey;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String timeLabel;
  final bool value;
  final Color color;
  final ValueChanged<bool> onToggle;
  final VoidCallback onPickTime;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SettingsTile(
      icon: icon,
      iconColor: iconColor,
      title: title,
      subtitle: subtitle,
      onTap: onPickTime,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            timeLabel,
            style: t.text.body.copyWith(
              color: value ? t.textPrimary : t.textSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          SizedBox(width: t.space.sm),
          FeatureSwitch(
            key: switchKey,
            value: value,
            color: color,
            onChanged: onToggle,
          ),
        ],
      ),
    );
  }
}

Future<int?> _showTimeSheet(
  BuildContext context, {
  required String title,
  required int initialMinutes,
}) {
  var draft = initialMinutes.clamp(0, 23 * 60 + 59);
  var hour = draft ~/ 60;
  var minute = draft % 60;
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (sheetContext) {
      final t = sheetContext.tokens;
      return AppSheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(title, style: t.text.section),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  child: const Text('取消'),
                ),
                SizedBox(width: t.space.xs),
                FilledButton(
                  onPressed: () => Navigator.of(sheetContext).pop(draft),
                  child: const Text('完成'),
                ),
              ],
            ),
            SizedBox(
              height: 216,
              child: Row(
                children: [
                  Expanded(
                    child: CupertinoPicker(
                      itemExtent: 40,
                      useMagnifier: true,
                      magnification: 1.08,
                      scrollController: FixedExtentScrollController(
                        initialItem: hour,
                      ),
                      onSelectedItemChanged: (index) {
                        hour = index;
                        draft = hour * 60 + minute;
                      },
                      children: [
                        for (var h = 0; h < 24; h++)
                          Center(
                            child: Text(
                              '${h.toString().padLeft(2, '0')} 时',
                              style: t.text.numberSmall,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: CupertinoPicker(
                      itemExtent: 40,
                      useMagnifier: true,
                      magnification: 1.08,
                      scrollController: FixedExtentScrollController(
                        initialItem: minute,
                      ),
                      onSelectedItemChanged: (index) {
                        minute = index;
                        draft = hour * 60 + minute;
                      },
                      children: [
                        for (var m = 0; m < 60; m++)
                          Center(
                            child: Text(
                              '${m.toString().padLeft(2, '0')} 分',
                              style: t.text.numberSmall,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}
