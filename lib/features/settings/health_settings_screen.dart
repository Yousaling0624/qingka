import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_tag.dart';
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
    ref.invalidate(todayHealthProvider);
    ref.invalidate(sevenDayAverageProvider);
  }

  Future<void> _sync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final summary = await ref
          .read(healthServiceProvider)
          .fetchToday(demo: ref.read(healthDemoProvider));
      ref.invalidate(todayHealthProvider);
      ref.invalidate(sevenDayAverageProvider);
      if (!mounted) return;
      showAppSnack(
        context,
        summary.hasData
            ? '已同步 ${summary.source} · 活动 ${summary.activeCalories.round()} kcal'
            : '没有读到健康数据，已使用演示/缓存',
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '同步失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final settings = ref.watch(settingsProvider).value ?? const {};
    final demo = settings[SettingsKeys.demoHealth] != 'false';
    final healthAsync = ref.watch(todayHealthProvider);

    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  t.space.lg,
                  t.space.sm,
                  t.space.lg,
                  t.space.xxs,
                ),
                child: Row(
                  children: [
                    AppIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: '返回',
                      onTap: () => context.pop(),
                    ),
                    SizedBox(width: t.space.md),
                    Expanded(
                      child: Text(
                        '健康数据',
                        style: t.text.pageTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    t.space.page,
                    t.space.md,
                    t.space.page,
                    t.space.xxl,
                  ),
                  children: [
                    SettingsGroup(
                      children: [
                        SettingsTile(
                          icon: Icons.science_rounded,
                          iconColor: t.warningStrong,
                          title: '使用演示数据',
                          subtitle: '模拟器或还没接 Health Connect 时使用',
                          trailing: Switch(value: demo, onChanged: _setDemo),
                        ),
                      ],
                    ),
                    SizedBox(height: t.space.lg),
                    AppCard(
                      child: healthAsync.when(
                        loading: () => const SizedBox(
                          height: 100,
                          child: Center(
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                        error: (error, _) => Text(
                          '读取失败：$error',
                          style: t.text.caption.copyWith(
                            color: t.warningStrong,
                          ),
                        ),
                        data: (health) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: t.space.sm,
                              runSpacing: t.space.xs,
                              children: [
                                Text('今日消耗', style: t.text.cardTitle),
                                _SourcePill(
                                  source: health.source,
                                  stale: health.stale,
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
                                    color: t.accentStrong,
                                  ),
                                ),
                                Expanded(
                                  child: StatColumn(
                                    label: '步数',
                                    value: '${health.steps}',
                                    unit: '步',
                                  ),
                                ),
                              ],
                            ),
                            if (health.updatedAt != null) ...[
                              SizedBox(height: t.space.md),
                              Text(
                                '更新于 ${formatDateTime(health.updatedAt!)}',
                                style: t.text.caption,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: t.space.gap),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _syncing ? null : _sync,
                        icon: _syncing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.sync_rounded, size: 19),
                        label: Text(_syncing ? '同步中…' : '立即同步'),
                      ),
                    ),
                    SizedBox(height: t.space.lg),
                    const SectionHeader(title: '数据路径'),
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '一加 13T 不能直接读取华为运动健康的数据。当前可行路径是：GT4 → Gadgetbridge → Health Connect（步数、活动热量）。后续会评估用 root 读取华为健康本地库。',
                            style: t.text.caption.copyWith(height: 1.6),
                          ),
                          SizedBox(height: t.space.sm),
                          Text(
                            'Health Connect 首次使用会请求读取权限；未安装、未授权或读取失败时，会自动回退到演示/缓存数据，并在首页标明来源。',
                            style: t.text.caption.copyWith(height: 1.6),
                          ),
                        ],
                      ),
                    ),
                    if (!demo) ...[
                      SizedBox(height: t.space.lg),
                      AppCard(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 18,
                              color: t.warningStrong,
                            ),
                            SizedBox(width: t.space.sm),
                            Expanded(
                              child: Text(
                                '已关闭演示数据。如果 Health Connect 没有数据，首页会显示“演示数据（健康数据不可用）”，不会假装是真实消耗。',
                                style: t.text.caption.copyWith(
                                  color: t.warningStrong,
                                  height: 1.6,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourcePill extends StatelessWidget {
  const _SourcePill({required this.source, required this.stale});

  final String source;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final demo = source.contains('演示') || source.contains('估算');
    return AppTag(
      label: stale ? '缓存 · $source' : source,
      foreground: demo ? t.warningStrong : t.accentStrong,
      background: demo ? t.warningSoft : t.accentSoft,
      dot: true,
    );
  }
}
