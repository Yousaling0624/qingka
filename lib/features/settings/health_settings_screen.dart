import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/services/notification_health_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

class HealthSettingsScreen extends ConsumerStatefulWidget {
  const HealthSettingsScreen({super.key});

  @override
  ConsumerState<HealthSettingsScreen> createState() =>
      _HealthSettingsScreenState();
}

class _HealthSettingsScreenState extends ConsumerState<HealthSettingsScreen>
    with WidgetsBindingObserver {
  bool _busy = false;
  bool _notificationBusy = false;
  bool _awaitingNotificationAccess = false;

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
    // Permissions may have changed in Health Connect or the system
    // notification-access page while this page was in the background.
    ref.invalidate(healthStatusProvider);
    ref.invalidate(todayHealthProvider);
    ref.invalidate(notificationHealthStateProvider);
    if (_awaitingNotificationAccess) {
      _awaitingNotificationAccess = false;
      _checkNotificationAccess();
    }
  }

  void _invalidateHealthProviders() {
    // The Drift settings stream emits on its own after a write; invalidating it
    // here would briefly rebuild the notification toggle with a stale value.
    ref.invalidate(todayHealthProvider);
    ref.invalidate(healthStatusProvider);
    ref.invalidate(notificationHealthStateProvider);
    ref.invalidate(sevenDayAverageProvider);
  }

  Future<void> _setDemo(bool value) async {
    await ref
        .read(databaseProvider)
        .setSetting(SettingsKeys.demoHealth, value.toString());
    if (!mounted) return;
    _invalidateHealthProviders();
  }

  Future<void> _setNotificationEnabled(bool value) async {
    await ref
        .read(databaseProvider)
        .setSetting(SettingsKeys.notificationHealthEnabled, value.toString());
    // The settings stream drives notificationHealthStateProvider and
    // todayHealthProvider, so the card and home update without a manual
    // invalidate that could race the stream and briefly re-enable capture.
  }

  Future<void> _openNotificationSettings() async {
    final opened = await ref
        .read(notificationHealthServiceProvider)
        .openSettings();
    if (!mounted) return;
    if (!opened) {
      showAppSnack(context, '无法打开系统设置，请手动前往「设置 → 通知使用权 → 轻卡」', error: true);
      return;
    }
    // The system page takes over the screen; check the result on resume.
    _awaitingNotificationAccess = true;
  }

  Future<void> _checkNotificationAccess() async {
    try {
      final state = await ref.read(notificationHealthStateProvider.future);
      if (!mounted) return;
      if (state.accessGranted) {
        await ref.read(notificationHealthServiceProvider).refresh();
        if (!mounted) return;
        _invalidateHealthProviders();
        showAppSnack(context, '已开启通知使用权，轻卡会自动读取健康通知');
      } else {
        showAppSnack(context, '还没有开启通知使用权，可再试一次', error: true);
      }
    } catch (e) {
      debugPrint('Notification access check failed: $e');
      if (!mounted) return;
      showAppSnack(context, '检查通知使用权失败，请稍后重试', error: true);
    }
  }

  Future<void> _refreshNotificationData() async {
    if (_notificationBusy) return;
    setState(() => _notificationBusy = true);
    try {
      final state = await ref.read(notificationHealthServiceProvider).refresh();
      if (!mounted) return;
      _invalidateHealthProviders();
      final sample = state.today;
      showAppSnack(
        context,
        sample == null
            ? '还没有读到健康通知，打开华为运动健康的活动通知后再试'
            : '已读取通知 · 活动 ${sample.activeCalories.round()} kcal',
      );
    } catch (e) {
      debugPrint('Notification refresh failed: $e');
      if (!mounted) return;
      showAppSnack(context, '读取通知失败，请稍后重试', error: true);
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _useNotificationData() async {
    await ref
        .read(databaseProvider)
        .setSetting(SettingsKeys.demoHealth, 'false');
    if (!mounted) return;
    _invalidateHealthProviders();
    showAppSnack(context, '已关闭演示数据，首页将使用通知里的活动热量');
  }

  Future<void> _handlePrimaryAction(HealthSummary real) async {
    if (_busy) return;
    final service = ref.read(healthServiceProvider);
    final needsAuthorization = healthNeedsAuthorization(real);
    setState(() => _busy = true);
    try {
      // Tapping 去授权 is the only place that may request permissions; 同步 and
      // 重试 only read the status granted by the system.
      final summary = needsAuthorization
          ? await service.authorize()
          : await service.fetchHealthConnectStatus();
      if (!mounted) return;

      if (summary.authorized) {
        await ref
            .read(databaseProvider)
            .setSetting(SettingsKeys.demoHealth, 'false');
        if (!mounted) return;
        _invalidateHealthProviders();
        // Let the settings stream emit the new demo flag before the home
        // provider rebuilds, otherwise it would fetch demo numbers again.
        await ref.read(settingsProvider.future);
        await ref.read(todayHealthProvider.future);
        if (!mounted) return;
        showAppSnack(
          context,
          summary.hasData
              ? '已连接 Health Connect · 活动 ${summary.activeCalories.round()} kcal'
              : '已连接 Health Connect，今日暂无数据',
        );
      } else {
        ref.invalidate(healthStatusProvider);
        ref.invalidate(todayHealthProvider);
        if (!mounted) return;
        showAppSnack(context, summary.message ?? '未完成授权，可重试', error: true);
      }
    } catch (e) {
      debugPrint('Health settings action failed: $e');
      if (!mounted) return;
      ref.invalidate(healthStatusProvider);
      ref.invalidate(todayHealthProvider);
      showAppSnack(context, '操作失败，请稍后重试', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _statusLabel({required bool demo, required HealthSummary? summary}) {
    if (demo) return '演示数据';
    if (summary == null) return '读取中';
    if (summary.partiallyGranted) return '已连接 · 部分权限';
    return switch (summary.access) {
      HealthAccessState.unavailable => '不可用',
      HealthAccessState.needsInstallOrUpdate => '需要安装/更新',
      HealthAccessState.unauthorized => '未授权',
      HealthAccessState.authorized => '已连接',
      HealthAccessState.authorizedNoData => '已连接 · 今日无数据',
      HealthAccessState.failed => '读取失败',
      HealthAccessState.demo => '演示数据',
    };
  }

  Color _statusColor(String label, AppTokens t) {
    if (label == '演示数据' ||
        label == '已连接' ||
        label == '已连接 · 今日无数据' ||
        label == '已连接 · 部分权限') {
      return t.accent;
    }
    if (label == '未授权' || label == '读取失败' || label == '需要安装/更新') {
      return t.warningStrong;
    }
    return t.textSecondary;
  }

  String? _actionLabel(HealthSummary? real) {
    if (_busy) return '授权中…';
    if (real == null) return null;
    switch (real.access) {
      case HealthAccessState.unavailable:
        return null;
      case HealthAccessState.needsInstallOrUpdate:
        return '安装/更新 Health Connect';
      case HealthAccessState.unauthorized:
        return '去授权';
      case HealthAccessState.authorized:
      case HealthAccessState.authorizedNoData:
        return real.stepsGranted &&
                real.activeCaloriesGranted &&
                real.basalGranted &&
                real.weightGranted
            ? '同步'
            : '补全授权';
      case HealthAccessState.failed:
        return '重试';
      case HealthAccessState.demo:
        return '同步';
    }
  }

  Widget? _notice({
    required bool demo,
    required HealthSummary? summary,
    required AppTokens t,
  }) {
    if (demo) {
      return const InlineNotice(
        message: '当前显示演示数据，不会读取 Health Connect。关闭演示并完成授权后显示真实步数与活动热量。',
        icon: Icons.science_outlined,
      );
    }
    if (summary == null) return null;
    if (summary.partiallyGranted ||
        (summary.authorized && summary.message != null)) {
      return InlineNotice(
        message: summary.message ?? '已连接，但缺少部分读取权限，可在 Health Connect 中补全授权。',
        icon: Icons.lock_outline_rounded,
        color: t.warningStrong,
      );
    }
    return switch (summary.access) {
      HealthAccessState.unavailable => InlineNotice(
        message:
            summary.message ?? '当前设备、工作资料或隐私空间不支持 Health Connect，无法读取步数与活动热量。',
        icon: Icons.block_rounded,
        color: t.warningStrong,
      ),
      HealthAccessState.needsInstallOrUpdate => InlineNotice(
        message: summary.message ?? '需要安装或更新 Health Connect 后才能读取步数与活动热量。',
        icon: Icons.download_rounded,
        color: t.warningStrong,
      ),
      HealthAccessState.unauthorized => InlineNotice(
        message: '尚未授权健康数据，授权后可读取步数、活动热量、基础代谢与体重，可点「去授权」重试。',
        icon: Icons.lock_outline_rounded,
        color: t.warningStrong,
      ),
      HealthAccessState.authorizedNoData => const InlineNotice(
        message: '已连接 Health Connect，今天还没有步数或活动热量数据。',
        icon: Icons.watch_later_outlined,
      ),
      HealthAccessState.failed => InlineNotice(
        message: summary.message ?? '读取健康数据失败，请稍后重试。',
        icon: Icons.error_outline_rounded,
        color: t.warningStrong,
      ),
      HealthAccessState.authorized || HealthAccessState.demo => null,
    };
  }

  void _showHelp() {
    final t = context.tokens;
    showAppSheet<void>(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('如何接入手表数据', style: t.text.section),
          SizedBox(height: t.space.md),
          const _HelpPoint(text: '手表或手环能把步数和活动热量写入 Health Connect 时，轻卡就能读取。'),
          SizedBox(height: t.space.md),
          const _HelpPoint(
            text:
                '体脂秤或健康 App 把基础代谢写入 Health Connect 后，轻卡会优先用它计算每日目标；没有时使用公式估算。',
          ),
          SizedBox(height: t.space.md),
          const _HelpPoint(
            text: '体脂秤写入 Health Connect 的最近一次体重会自动同步到体重记录；同一天已有记录时不会重复写入。',
          ),
          SizedBox(height: t.space.md),
          const _HelpPoint(
            text: '在手机安装或打开 Health Connect，并在手表 App 里开启与 Health Connect 的同步。',
          ),
          SizedBox(height: t.space.md),
          const _HelpPoint(
            text: '华为运动健康不写入 Health Connect 时，可以在下方「从通知读取」开启通知使用权。',
          ),
          SizedBox(height: t.space.md),
          const _HelpPoint(
            text: '未授权时步数与活动热量会显示 —；如需先体验，可开启「使用演示数据」，它不会读取真实健康数据。',
          ),
        ],
      ),
    );
  }

  void _showNotificationHelp() {
    final t = context.tokens;
    showAppSheet<void>(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('如何从通知读取', style: t.text.section),
          SizedBox(height: t.space.md),
          const _HelpPoint(
            text: '在华为运动健康里打开今日活动 / 步数通知。不同版本入口可能不同，通常在「我的 → 设置 → 消息通知」，或手表的活动通知卡片。',
          ),
          SizedBox(height: t.space.md),
          const _HelpPoint(
            text: '点「去开启通知使用权」，在系统列表中找到「轻卡」并允许。系统设置路径通常是「设置 → 通知使用权 → 轻卡」。',
          ),
          SizedBox(height: t.space.md),
          const _HelpPoint(
            text: '回到轻卡。通知里出现「今日活动热量 / 步数」后会自动读取；不同版本文案不同，只要包含活动热量或步数就能识别。',
          ),
          SizedBox(height: t.space.md),
          const _HelpPoint(
            text: '轻卡只读取华为运动健康等健康 App 的通知，不保存其他通知内容，也不会上传。没有步数时只更新活动热量。',
          ),
          SizedBox(height: t.space.md),
          const _HelpPoint(text: '如果首页还在演示数据，关闭演示后才会使用通知数据；也可以在本页点「使用通知数据」。'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final settings = ref.watch(settingsProvider).value ?? const {};
    final demo = settings[SettingsKeys.demoHealth] != 'false';
    final demoHealthAsync = ref.watch(todayHealthProvider);
    final realHealthAsync = ref.watch(healthStatusProvider);
    final realHealth = realHealthAsync.value;
    final displayAsync = demo ? demoHealthAsync : realHealthAsync;
    final display = displayAsync.value;
    final notice = _notice(demo: demo, summary: display, t: t);
    final notificationAsync = ref.watch(notificationHealthStateProvider);
    final notificationState = notificationAsync.value;
    final notificationEnabled = ref.watch(notificationHealthEnabledProvider);
    final usingNotification =
        !demo && demoHealthAsync.value?.fromNotification == true;
    final notificationSample = notificationState?.today;
    final offerNotificationData =
        demo &&
        notificationEnabled &&
        notificationState?.accessGranted == true &&
        notificationSample != null;

    return AppDetailScaffold(
      title: '健康数据',
      onBack: () => context.pop(),
      children: [
        AppCard(
          child: displayAsync.when(
            loading: () => Padding(
              padding: EdgeInsets.symmetric(vertical: t.space.xl),
              child: Center(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: t.accentStrong,
                ),
              ),
            ),
            error: (error, _) => Text(
              '读取健康数据失败，请稍后重试',
              style: t.text.caption.copyWith(color: t.warningStrong),
            ),
            data: (summary) => _statusCard(
              summary: summary,
              statusLabel: _statusLabel(demo: demo, summary: realHealth),
              realHealth: realHealth,
              t: t,
            ),
          ),
        ),
        if (notice != null) ...[SizedBox(height: t.space.md), notice],
        if (offerNotificationData) ...[
          SizedBox(height: t.space.md),
          InlineNotice(
            message:
                '通知里已读到今日${_notificationSampleSummary(notificationSample)}，关闭演示数据后首页会使用它。',
            icon: Icons.notifications_active_rounded,
            action: TextButton(
              onPressed: _useNotificationData,
              child: const Text('使用'),
            ),
          ),
        ],
        SizedBox(height: t.space.lg),
        _notificationCard(
          state: notificationState,
          loading: notificationAsync.isLoading && !notificationAsync.hasValue,
          enabled: notificationEnabled,
          usingNotification: usingNotification,
          busy: _notificationBusy,
          t: t,
        ),
        SizedBox(height: t.space.lg),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.science_rounded,
              iconColor: t.textSecondary,
              title: '使用演示数据',
              subtitle: '模拟器、还没接 Health Connect 或健康通知时使用',
              trailing: FeatureSwitch(
                value: demo,
                color: t.featureHealth,
                onChanged: _setDemo,
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.md),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.help_outline_rounded,
              iconColor: t.textSecondary,
              title: '如何接入手表数据',
              onTap: _showHelp,
            ),
          ],
        ),
      ],
    );
  }

  Widget _notificationCard({
    required NotificationHealthState? state,
    required bool loading,
    required bool enabled,
    required bool usingNotification,
    required bool busy,
    required AppTokens t,
  }) {
    final supported = state?.supported == true;
    final accessGranted = state?.accessGranted == true;
    final sample = state?.today;
    final statusLabel = _notificationStatusLabel(state, enabled: enabled);
    final statusColor = _notificationStatusColor(statusLabel, t);
    final description = _notificationDescription(state, enabled: enabled);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              FeatureIcon(
                icon: Icons.notifications_active_rounded,
                color: t.featureHealth,
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('健康通知', style: t.text.cardTitle),
                    SizedBox(height: t.space.xxs),
                    Row(
                      children: [
                        Container(
                          width: t.space.xs,
                          height: t.space.xs,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        SizedBox(width: t.space.xs),
                        Flexible(
                          child: Text(
                            statusLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.text.caption,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (usingNotification) ...[
                SizedBox(width: t.space.sm),
                AppTag(
                  label: '当前使用',
                  foreground: t.accentStrong,
                  background: t.accentSoft,
                ),
              ],
            ],
          ),
          if (loading) ...[
            SizedBox(height: t.space.lg),
            Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: t.accentStrong,
              ),
            ),
          ] else ...[
            SizedBox(height: t.space.md),
            Text(description, style: t.text.caption.copyWith(height: 1.5)),
            if (sample != null && enabled) ...[
              SizedBox(height: t.space.lg),
              Row(
                children: [
                  Expanded(
                    child: StatColumn(
                      label: '活动热量',
                      value: sample.activeCalories > 0
                          ? '${sample.activeCalories.round()}'
                          : '—',
                      unit: sample.activeCalories > 0 ? 'kcal' : null,
                      color: sample.activeCalories > 0
                          ? t.featureHealth
                          : t.textSecondary,
                      alignment: CrossAxisAlignment.start,
                    ),
                  ),
                  Expanded(
                    child: StatColumn(
                      label: '步数',
                      value: sample.steps > 0
                          ? _formatSteps(sample.steps)
                          : '—',
                      unit: sample.steps > 0 ? '步' : null,
                      alignment: CrossAxisAlignment.start,
                    ),
                  ),
                ],
              ),
              SizedBox(height: t.space.md),
              Text(
                '来自 ${sample.sourceLabel} · 更新于 ${formatDateTime(sample.updatedAt)}',
                style: t.text.caption,
              ),
            ],
            if (!enabled) ...[
              SizedBox(height: t.space.md),
              PillButton(
                label: '开启通知读取',
                style: PillButtonStyle.secondary,
                expand: true,
                onPressed: () => _setNotificationEnabled(true),
              ),
            ] else if (!accessGranted) ...[
              SizedBox(height: t.space.md),
              PillButton(
                label: '去开启通知使用权',
                style: PillButtonStyle.primary,
                expand: true,
                loading: busy,
                onPressed: _openNotificationSettings,
              ),
              SizedBox(height: t.space.sm),
              Text('系统设置 → 通知使用权 → 轻卡', style: t.text.caption),
            ] else ...[
              SizedBox(height: t.space.md),
              PillButton(
                label: sample == null ? '重新读取' : '同步最新通知',
                style: PillButtonStyle.secondary,
                expand: true,
                loading: busy,
                onPressed: _refreshNotificationData,
              ),
            ],
          ],
          SizedBox(height: t.space.md),
          Container(height: t.space.hairline, color: t.divider),
          SizedBox(height: t.space.sm),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('从通知读取', style: t.text.bodyStrong),
                    SizedBox(height: t.space.xxxs),
                    Text('关闭后不再读取通知里的步数与活动热量', style: t.text.caption),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              FeatureSwitch(
                value: enabled,
                color: t.featureHealth,
                onChanged: supported ? _setNotificationEnabled : null,
              ),
            ],
          ),
          SizedBox(height: t.space.sm),
          Row(
            children: [
              Icon(Icons.lock_outline_rounded, size: 14, color: t.textTertiary),
              SizedBox(width: t.space.xs),
              Expanded(
                child: Text('只读取健康 App 的通知，仅存本机', style: t.text.caption),
              ),
              TextButton(
                onPressed: _showNotificationHelp,
                child: const Text('如何开启'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _notificationStatusLabel(
    NotificationHealthState? state, {
    required bool enabled,
  }) {
    if (state == null) return '读取中';
    if (!state.supported) return '不支持';
    if (!enabled) return '已关闭';
    if (!state.accessGranted) return '未开启通知使用权';
    if (state.today == null) return '已开启 · 今日无数据';
    return '已读取 · ${state.today!.sourceLabel}';
  }

  Color _notificationStatusColor(String label, AppTokens t) {
    if (label.startsWith('已读取') || label == '已开启 · 今日无数据') {
      return t.accent;
    }
    if (label == '未开启通知使用权' || label == '不支持') {
      return t.warningStrong;
    }
    return t.textSecondary;
  }

  String _notificationDescription(
    NotificationHealthState? state, {
    required bool enabled,
  }) {
    if (state == null) return '正在读取通知状态…';
    if (!state.supported) return '当前平台不支持从通知读取健康数据。';
    if (!enabled) {
      return '已关闭通知读取。开启后可从华为运动健康等通知中获取步数与活动热量。';
    }
    if (!state.accessGranted) {
      return '华为运动健康等 App 会在通知里显示今日步数和活动热量。轻卡只读取这些健康 App 的通知，内容只保存在本机。';
    }
    if (state.today == null) {
      return '通知使用权已开启。在华为运动健康里打开今日活动通知后，这里会自动出现步数与活动热量。';
    }
    return '来自通知的今日活动数据。通知更新后会自动同步；没有步数时只更新活动热量。';
  }

  String _notificationSampleSummary(NotificationHealthSample? sample) {
    if (sample == null) return '活动数据';
    final parts = <String>[
      if (sample.activeCalories > 0) '活动 ${sample.activeCalories.round()} kcal',
      if (sample.steps > 0) '${_formatSteps(sample.steps)} 步',
    ];
    return parts.isEmpty ? '活动数据' : parts.join('、');
  }

  String _weightCaption(HealthSummary summary) {
    final weight = summary.latestWeightKg;
    if (summary.hasWeight) {
      final at = summary.weightAt;
      return '体重 ${weight!.toStringAsFixed(1)} kg 来自 Health Connect'
          '${at == null ? '' : '（${formatDateTime(at)}）'}，已同步到体重记录。';
    }
    if (summary.weightGranted) return 'Health Connect 暂未写入体重记录。';
    return '未授权体重，无法读取最新体重；可点「补全授权」。';
  }

  Widget _statusCard({
    required HealthSummary summary,
    required String statusLabel,
    required HealthSummary? realHealth,
    required AppTokens t,
  }) {
    final actionLabel = _actionLabel(realHealth);
    final placeholder =
        !summary.isDemo && !summary.authorized && !summary.hasData;
    final showBasal = !summary.isDemo && realHealth?.hasBasalCalories == true;
    VoidCallback? onAction;
    if (realHealth != null && !_busy) {
      final real = realHealth;
      onAction = () => _handlePrimaryAction(real);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            FeatureIcon(icon: Icons.watch_rounded, color: t.featureHealth),
            SizedBox(width: t.space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Health Connect', style: t.text.cardTitle),
                  SizedBox(height: t.space.xxs),
                  Row(
                    children: [
                      Container(
                        width: t.space.xs,
                        height: t.space.xs,
                        decoration: BoxDecoration(
                          color: _statusColor(statusLabel, t),
                          shape: BoxShape.circle,
                        ),
                      ),
                      SizedBox(width: t.space.xs),
                      Flexible(
                        child: Text(
                          statusLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.text.caption,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (actionLabel != null) ...[
          SizedBox(height: t.space.md),
          PillButton(
            label: actionLabel,
            style: PillButtonStyle.primary,
            expand: true,
            loading: _busy,
            onPressed: onAction,
          ),
        ],
        SizedBox(height: t.space.lg),
        Row(
          children: [
            Expanded(
              child: StatColumn(
                label: '活动热量',
                value: placeholder ? '—' : '${summary.activeCalories.round()}',
                unit: placeholder ? null : 'kcal',
                color: placeholder ? t.textSecondary : t.featureHealth,
                alignment: CrossAxisAlignment.start,
              ),
            ),
            Expanded(
              child: StatColumn(
                label: '步数',
                value: placeholder ? '—' : _formatSteps(summary.steps),
                unit: placeholder ? null : '步',
                alignment: CrossAxisAlignment.start,
              ),
            ),
            Expanded(
              child: StatColumn(
                label: '基础代谢',
                value: showBasal
                    ? _formatSteps(realHealth!.basalCalories!.round())
                    : '—',
                unit: showBasal ? 'kcal' : null,
                color: showBasal ? t.featureHealth : t.textSecondary,
                alignment: CrossAxisAlignment.start,
              ),
            ),
          ],
        ),
        if (!summary.isDemo && realHealth != null && realHealth.authorized) ...[
          SizedBox(height: t.space.sm),
          Text(
            realHealth.hasBasalCalories
                ? '基础代谢来自 Health Connect，用于计算每日目标。'
                : realHealth.basalGranted
                ? 'Health Connect 暂未写入基础代谢，目标将使用公式估算。'
                : '未授权基础代谢，目标将使用公式估算；可点「补全授权」。',
            style: t.text.caption,
          ),
          SizedBox(height: t.space.xxs),
          Text(_weightCaption(realHealth), style: t.text.caption),
        ],
        SizedBox(height: t.space.md),
        Container(height: t.space.hairline, color: t.divider),
        SizedBox(height: t.space.md),
        Text(
          summary.updatedAt == null
              ? '还没有同步'
              : '更新于 ${formatDateTime(summary.updatedAt!)}',
          style: t.text.caption,
        ),
      ],
    );
  }
}

bool healthNeedsAuthorization(HealthSummary summary) =>
    summary.access == HealthAccessState.unauthorized ||
    summary.access == HealthAccessState.needsInstallOrUpdate ||
    (summary.authorized &&
        (!summary.stepsGranted ||
            !summary.activeCaloriesGranted ||
            !summary.basalGranted ||
            !summary.weightGranted));

String _formatSteps(int steps) {
  final text = steps.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    if (i > 0 && (text.length - i) % 3 == 0) buffer.write(',');
    buffer.write(text[i]);
  }
  return buffer.toString();
}

class _HelpPoint extends StatelessWidget {
  const _HelpPoint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: t.space.xxxs),
          child: Icon(
            Icons.check_circle_outline_rounded,
            size: AppMetrics.iconGlyphSize,
            color: t.featureHealth,
          ),
        ),
        SizedBox(width: t.space.sm),
        Expanded(child: Text(text, style: t.text.body.copyWith(height: 1.6))),
      ],
    );
  }
}
