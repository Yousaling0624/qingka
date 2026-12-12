import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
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
    // Permissions may have changed in the Health Connect app while this page
    // was in the background.
    ref.invalidate(healthStatusProvider);
    ref.invalidate(todayHealthProvider);
  }

  void _invalidateHealthProviders() {
    ref.invalidate(settingsProvider);
    ref.invalidate(todayHealthProvider);
    ref.invalidate(healthStatusProvider);
    ref.invalidate(sevenDayAverageProvider);
  }

  Future<void> _setDemo(bool value) async {
    await ref
        .read(databaseProvider)
        .setSetting(SettingsKeys.demoHealth, value.toString());
    if (!mounted) return;
    _invalidateHealthProviders();
  }

  Future<void> _handlePrimaryAction(HealthSummary real) async {
    if (_busy) return;
    final service = ref.read(healthServiceProvider);
    final needsAuthorization =
        real.access == HealthAccessState.unauthorized ||
        real.access == HealthAccessState.needsInstallOrUpdate;
    setState(() => _busy = true);
    try {
      // Tapping 去授权 is the only place that may request permissions; 同步 and
      // 重试 only read the status granted by the system.
      final summary = needsAuthorization
          ? await service.authorize()
          : await service.fetchToday(demo: false);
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
        return '同步';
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
    if (summary.partiallyGranted) {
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
        message: '尚未授权健康数据，授权后可读取步数与活动热量，可点「去授权」重试。',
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
            text: '在手机安装或打开 Health Connect，并在手表 App 里开启与 Health Connect 的同步。',
          ),
          SizedBox(height: t.space.md),
          const _HelpPoint(
            text: '未授权时步数与活动热量会显示 —；如需先体验，可开启「使用演示数据」，它不会读取真实健康数据。',
          ),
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
        SizedBox(height: t.space.lg),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.science_rounded,
              iconColor: t.textSecondary,
              title: '使用演示数据',
              subtitle: '模拟器或还没接 Health Connect 时使用',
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

  Widget _statusCard({
    required HealthSummary summary,
    required String statusLabel,
    required HealthSummary? realHealth,
    required AppTokens t,
  }) {
    final actionLabel = _actionLabel(realHealth);
    final placeholder =
        !summary.isDemo && !summary.authorized && !summary.hasData;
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
          ],
        ),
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
