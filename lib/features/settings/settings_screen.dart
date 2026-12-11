import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/widgets/common.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider).value;
    final targets = ref.watch(macroTargetsProvider);
    final settings = ref.watch(settingsProvider).value ?? const {};
    final aiConfig = ref.watch(aiConfigProvider).value ?? AiConfig.defaults;
    final plan = ref.watch(fastingPlanProvider);
    final demo = settings[SettingsKeys.demoHealth] != 'false';
    final reduce = settings[SettingsKeys.reduceGlass] == 'true';

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: pagePadding,
      children: [
        const Text(
          '我的',
          style: TextStyle(
            fontSize: AppFontSizes.s28,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
          ),
        ),
        const SizedBox(height: AppSpacing.s3),
        const Text(
          '本地优先 · 数据默认只在这台手机上',
          style: TextStyle(fontSize: AppFontSizes.s12, color: AppColors.muted),
        ),
        const SizedBox(height: AppSpacing.s16),
        GlassCard(
          radius: AppRadii.r26,
          padding: const EdgeInsets.all(AppSpacing.s18),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.r19),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppColors.mint, AppColors.mintDeep],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.mint.withValues(alpha: 0.22),
                      blurRadius: 18,
                      offset: const Offset(0, 7),
                    ),
                  ],
                ),
                child: const Text(
                  '轻',
                  style: TextStyle(
                    fontSize: AppFontSizes.s24,
                    fontWeight: FontWeight.w800,
                    color: AppColors.onMint,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.s14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '轻卡用户',
                      style: TextStyle(
                        fontSize: AppFontSizes.s17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s3),
                    Text(
                      profile == null
                          ? '完善资料后开始记录'
                          : '目标 ${profile.goalWeightKg.toStringAsFixed(1)} kg · 每周 ${profile.weeklyRateKg.abs().toStringAsFixed(2)} kg',
                      style: const TextStyle(
                        fontSize: AppFontSizes.s11,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              GlassIconButton(
                icon: Icons.edit_rounded,
                size: 38,
                tooltip: '编辑资料',
                onTap: () => context.push('/settings/profile'),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.s18),
        const SectionHeader(title: '目标'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.flag_rounded,
              title: '每日目标',
              subtitle: targets == null
                  ? '还没有设置'
                  : '${targets.calories} kcal · 蛋白 ${targets.proteinG.round()}g / 脂肪 ${targets.fatG.round()}g / 碳水 ${targets.carbsG.round()}g',
              onTap: () => context.push('/settings/targets'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.s18),
        const SectionHeader(title: '记录与数据'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.auto_awesome_rounded,
              title: 'AI 识别',
              subtitle: aiConfig.hasKey
                  ? '已配置 · ${aiConfig.model}'
                  : '演示模式 · 未配置 API Key',
              onTap: () => context.push('/settings/ai'),
            ),
            SettingsTile(
              icon: Icons.watch_rounded,
              title: '健康数据',
              subtitle: demo ? '演示数据' : 'Health Connect',
              onTap: () => context.push('/settings/health'),
            ),
            SettingsTile(
              icon: Icons.timelapse_rounded,
              title: '轻断食',
              subtitle: plan.enabled
                  ? '${plan.protocol} · ${formatHour(plan.startHour)}–${formatHour(plan.endHour)}'
                  : '三餐模式',
              onTap: () => context.push('/settings/fasting'),
            ),
            SettingsTile(
              icon: Icons.backup_rounded,
              title: '备份与恢复',
              subtitle: '导出 JSON 文件，或从备份导入',
              onTap: () => context.push('/settings/backup'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.s18),
        const SectionHeader(title: '通用'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.blur_on_rounded,
              title: '降低透明效果',
              subtitle: '关闭实时模糊，提升低端机流畅度',
              trailing: Switch.adaptive(
                value: reduce,
                activeThumbColor: AppColors.mint,
                onChanged: (value) async {
                  reduceGlassNotifier.value = value;
                  await ref
                      .read(databaseProvider)
                      .setSetting(SettingsKeys.reduceGlass, value.toString());
                },
              ),
            ),
            const SettingsTile(
              icon: Icons.notifications_none_rounded,
              title: '提醒',
              subtitle: '喝水、吃饭和断食窗口提醒',
              trailing: Text(
                '后续版本',
                style: TextStyle(
                  fontSize: AppFontSizes.s10,
                  color: AppColors.muted,
                ),
              ),
            ),
            SettingsTile(
              icon: Icons.info_outline_rounded,
              title: '关于轻卡',
              subtitle: 'v1.0.0 · 本地优先',
              onTap: () => _showAbout(context),
            ),
            SettingsTile(
              icon: Icons.delete_sweep_rounded,
              title: '清空本机数据',
              subtitle: '删除记录、目标与设置，重新开始',
              iconColor: AppColors.red,
              onTap: () => _clearData(context, ref),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.s20),
        const Center(
          child: Text(
            '食物数据来自自建中餐库与公开许可来源\n健康数据优先读取 Health Connect',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: AppFontSizes.s10,
              color: AppColors.muted,
              height: 1.6,
            ),
          ),
        ),
      ],
    );
  }

  void _showAbout(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [AppColors.mint, AppColors.mintDeep],
                ),
              ),
              child: const Icon(
                Icons.eco_rounded,
                size: 21,
                color: AppColors.onMint,
              ),
            ),
            const SizedBox(width: AppSpacing.s10),
            const Text('轻卡'),
          ],
        ),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'v1.0.0',
              style: TextStyle(
                fontSize: AppFontSizes.s12,
                color: AppColors.muted,
              ),
            ),
            SizedBox(height: AppSpacing.s12),
            Text(
              '一个本地优先的每日热量、宏量营养与热量缺口记录工具。',
              style: TextStyle(fontSize: AppFontSizes.s13, height: 1.55),
            ),
            SizedBox(height: AppSpacing.s12),
            Text(
              '食物库：自建中餐菜品与 USDA / 台湾食药署等公开许可来源整理。\n'
              '健康数据：Health Connect（步数、活动热量）。\n'
              'AI 识别：可配置任意 OpenAI 兼容的视觉模型。',
              style: TextStyle(
                fontSize: AppFontSizes.s11,
                color: AppColors.muted,
                height: 1.6,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              showLicensePage(
                context: context,
                applicationName: '轻卡',
                applicationVersion: '1.0.0',
              );
            },
            child: const Text('开源许可'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _clearData(BuildContext context, WidgetRef ref) async {
    final ok = await confirmAction(
      context,
      title: '清空所有数据？',
      message: '会删除资料、目标、饮食记录、体重、健康缓存和设置，并重新载入食物库。此操作无法撤销。',
      confirmLabel: '清空',
      destructive: true,
    );
    if (!ok) return;
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final db = ref.read(databaseProvider);
      await db.clearAllData();
      await db.seedIfNeeded();
      await ref.read(aiServiceProvider).clearApiKey();
      ref.invalidate(profileProvider);
      ref.invalidate(targetsProvider);
      ref.invalidate(settingsProvider);
      ref.invalidate(foodsProvider);
      ref.invalidate(weightLogsProvider);
      ref.invalidate(todayEntriesProvider);
      ref.invalidate(todayHealthProvider);
      ref.invalidate(sevenDayAverageProvider);
      ref.invalidate(daySummariesProvider);
      ref.invalidate(aiConfigProvider);
      messenger.showSnackBar(const SnackBar(content: Text('已清空，重新开始吧')));
    } catch (e) {
      if (!context.mounted) return;
      showAppSnack(context, '清空失败：$e', error: true);
    }
  }
}
