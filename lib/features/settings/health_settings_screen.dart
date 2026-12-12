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

class _HealthSettingsScreenState extends ConsumerState<HealthSettingsScreen> {
  bool _syncing = false;

  Future<void> _setDemo(bool value) async {
    await ref
        .read(databaseProvider)
        .setSetting(SettingsKeys.demoHealth, value.toString());
    ref.invalidate(settingsProvider);
    ref.invalidate(todayHealthProvider);
    ref.invalidate(sevenDayAverageProvider);
  }

  Future<void> _sync() async {
    if (_syncing) return;
    final wasDemo = ref.read(healthDemoProvider);
    setState(() => _syncing = true);
    try {
      // Tapping 去授权 must ask Health Connect even when demo mode is on.
      final summary = await ref
          .read(healthServiceProvider)
          .fetchToday(demo: false);
      final unavailable =
          summary.source.contains('未授权') ||
          summary.source.contains('演示') ||
          summary.source.contains('估算') ||
          summary.source.toLowerCase().contains('demo');
      if (wasDemo && !unavailable) {
        await ref
            .read(databaseProvider)
            .setSetting(SettingsKeys.demoHealth, 'false');
      }
      ref.invalidate(settingsProvider);
      ref.invalidate(todayHealthProvider);
      ref.invalidate(sevenDayAverageProvider);
      if (!mounted) return;
      showAppSnack(
        context,
        unavailable
            ? '没有读到健康数据，请检查 Health Connect 授权和手表同步'
            : '已同步健康数据 · 活动 ${summary.activeCalories.round()} kcal',
        error: unavailable,
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '同步失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  String _sourceLabel(HealthSummary health, bool demo) {
    if (demo) return '演示数据';
    if (health.source.contains('未授权')) return '未授权';
    if (health.source.contains('演示') ||
        health.source.contains('估算') ||
        health.source.toLowerCase().contains('demo')) {
      return '未连接';
    }
    if (health.stale) return '缓存';
    return '已连接';
  }

  Color _statusColor(String label, AppTokens t) => switch (label) {
    '已连接' => t.accent,
    '未授权' => t.warningStrong,
    _ => t.textSecondary,
  };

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
          const _HelpPoint(text: '首次使用会请求读取权限；未授权或暂时读不到数据时，会显示演示数据，并在首页标明来源。'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final settings = ref.watch(settingsProvider).value ?? const {};
    final demo = settings[SettingsKeys.demoHealth] != 'false';
    final healthAsync = ref.watch(todayHealthProvider);
    final health = healthAsync.value;

    return AppDetailScaffold(
      title: '健康数据',
      onBack: () => context.pop(),
      children: [
        AppCard(
          child: healthAsync.when(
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
              '读取失败：$error',
              style: t.text.caption.copyWith(color: t.warningStrong),
            ),
            data: (summary) => _statusCard(summary, demo, t),
          ),
        ),
        if (health != null && !demo && !health.hasData) ...[
          SizedBox(height: t.space.md),
          const InlineNotice(
            message: '没有读到健康数据，请确认 Health Connect 授权和手表同步',
            icon: Icons.info_outline_rounded,
          ),
        ],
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

  Widget _statusCard(HealthSummary health, bool demo, AppTokens t) {
    final label = _sourceLabel(health, demo);
    final connected = label == '已连接';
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
                          color: _statusColor(label, t),
                          shape: BoxShape.circle,
                        ),
                      ),
                      SizedBox(width: t.space.xs),
                      Text(label, style: t.text.caption),
                    ],
                  ),
                ],
              ),
            ),
            SizedBox(width: t.space.sm),
            PillButton(
              label: connected ? '同步' : '去授权',
              style: PillButtonStyle.primary,
              height: AppMetrics.secondaryButtonHeight,
              loading: _syncing,
              onPressed: _syncing ? null : _sync,
            ),
          ],
        ),
        SizedBox(height: t.space.lg),
        Row(
          children: [
            Expanded(
              child: StatColumn(
                label: '活动热量',
                value: '${health.activeCalories.round()}',
                unit: 'kcal',
                color: t.featureHealth,
                alignment: CrossAxisAlignment.start,
              ),
            ),
            Expanded(
              child: StatColumn(
                label: '步数',
                value: _formatSteps(health.steps),
                unit: '步',
                alignment: CrossAxisAlignment.start,
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.md),
        Container(height: t.space.hairline, color: t.divider),
        SizedBox(height: t.space.md),
        Text(
          health.updatedAt == null
              ? '还没有同步'
              : '更新于 ${formatDateTime(health.updatedAt!)}',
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
