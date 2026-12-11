import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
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
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.s16,
                  AppSpacing.s8,
                  AppSpacing.s16,
                  AppSpacing.s4,
                ),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: '返回',
                      onTap: () => context.pop(),
                    ),
                    const SizedBox(width: AppSpacing.s12),
                    const Expanded(
                      child: Text(
                        '健康数据',
                        style: TextStyle(
                          fontSize: AppFontSizes.s21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.s20,
                    AppSpacing.s10,
                    AppSpacing.s20,
                    AppSpacing.s32,
                  ),
                  children: [
                    GlassCard(
                      radius: AppRadii.r24,
                      padding: const EdgeInsets.all(AppSpacing.s16),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.science_rounded,
                            size: 21,
                            color: AppColors.orange,
                          ),
                          const SizedBox(width: AppSpacing.s12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '使用演示数据',
                                  style: TextStyle(
                                    fontSize: AppFontSizes.s14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                SizedBox(height: AppSpacing.s2),
                                Text(
                                  '模拟器或还没接 Health Connect 时使用',
                                  style: TextStyle(
                                    fontSize: AppFontSizes.s10_5,
                                    color: AppColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch.adaptive(
                            value: demo,
                            activeThumbColor: AppColors.mint,
                            onChanged: _setDemo,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    GlassCard(
                      radius: AppRadii.r24,
                      padding: const EdgeInsets.all(AppSpacing.s18),
                      child: healthAsync.when(
                        loading: () => const SizedBox(
                          height: 100,
                          child: Center(
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.mint,
                            ),
                          ),
                        ),
                        error: (error, _) => Text(
                          '读取失败：$error',
                          style: const TextStyle(
                            fontSize: AppFontSizes.s12,
                            color: AppColors.orange,
                          ),
                        ),
                        data: (health) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Text(
                                  '今日消耗',
                                  style: TextStyle(
                                    fontSize: AppFontSizes.s14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const Spacer(),
                                _SourcePill(
                                  source: health.source,
                                  stale: health.stale,
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.s14),
                            Row(
                              children: [
                                Expanded(
                                  child: StatColumn(
                                    label: '活动热量',
                                    value: '${health.activeCalories.round()}',
                                    unit: 'kcal',
                                    color: AppColors.mint,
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
                              const SizedBox(height: AppSpacing.s12),
                              Text(
                                '更新于 ${formatDateTime(health.updatedAt!)}',
                                style: const TextStyle(
                                  fontSize: AppFontSizes.s10,
                                  color: AppColors.muted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s12),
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
                    const SizedBox(height: AppSpacing.s16),
                    const GlassCard(
                      radius: AppRadii.r20,
                      padding: EdgeInsets.all(AppSpacing.s15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '数据路径',
                            style: TextStyle(
                              fontSize: AppFontSizes.s13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          SizedBox(height: AppSpacing.s8),
                          Text(
                            '一加 13T 不能直接读取华为运动健康的数据。当前可行路径是：GT4 → Gadgetbridge → Health Connect（步数、活动热量）。后续会评估用 root 读取华为健康本地库。',
                            style: TextStyle(
                              fontSize: AppFontSizes.s10_5,
                              color: AppColors.muted,
                              height: 1.6,
                            ),
                          ),
                          SizedBox(height: AppSpacing.s8),
                          Text(
                            'Health Connect 首次使用会请求读取权限；未安装、未授权或读取失败时，会自动回退到演示/缓存数据，并在首页标明来源。',
                            style: TextStyle(
                              fontSize: AppFontSizes.s10_5,
                              color: AppColors.muted,
                              height: 1.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!demo) ...[
                      const SizedBox(height: AppSpacing.s12),
                      const GlassCard(
                        radius: AppRadii.r20,
                        tint: AppColors.orange,
                        padding: EdgeInsets.all(AppSpacing.s15),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 17,
                              color: AppColors.orange,
                            ),
                            SizedBox(width: AppSpacing.s9),
                            Expanded(
                              child: Text(
                                '已关闭演示数据。如果 Health Connect 没有数据，首页会显示“演示数据（健康数据不可用）”，不会假装是真实消耗。',
                                style: TextStyle(
                                  fontSize: AppFontSizes.s10_5,
                                  color: AppColors.muted,
                                  height: 1.55,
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
    final demo = source.contains('演示') || source.contains('估算');
    final color = demo ? AppColors.orange : AppColors.mint;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.s8,
        vertical: AppSpacing.s4,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadii.r99),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Text(
        stale ? '缓存 · $source' : source,
        style: TextStyle(
          fontSize: AppFontSizes.s9_5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
