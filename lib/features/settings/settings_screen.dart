import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/local_model.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/repositories/settings_repository.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/accent_picker.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_page_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final profile = ref.watch(profileProvider).value;
    final targets = ref.watch(macroTargetsProvider);
    final activePlan = ref.watch(activePlanProvider).value;
    final settings = ref.watch(settingsProvider).value ?? const {};
    final aiConfig = ref.watch(aiConfigProvider).value ?? AiConfig.defaults;
    final local = ref.watch(localModelProvider);
    final plan = ref.watch(fastingPlanProvider);
    final reminders = ref.watch(reminderSettingsProvider);
    final demo = settings[SettingsKeys.demoHealth] != 'false';
    final reduce = settings[SettingsKeys.reduceGlass] == 'true';

    return AppPageScaffold(
      title: '我的',
      subtitle: '本地优先 · 数据默认只在这台手机上',
      children: [
        BentoCard(
          color: t.accentSoft,
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.card,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '轻',
                  style: t.text.numberLarge.copyWith(color: t.accentStrong),
                ),
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('轻卡用户', style: t.text.section),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      profile == null
                          ? '完善资料后开始记录'
                          : '目标 ${profile.goalWeightKg.toStringAsFixed(1)} kg · '
                                '每周 ${profile.weeklyRateKg.abs().toStringAsFixed(2)} kg',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: t.text.caption,
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              AppIconButton(
                icon: Icons.edit_rounded,
                size: 36,
                iconSize: 18,
                tooltip: '编辑资料',
                onTap: () => context.push('/settings/profile'),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.xxl),
        const AppSectionTitle(title: '计划与方案'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.flag_circle_rounded,
              iconColor: t.featureTargets,
              title: '减脂计划',
              subtitle: activePlan == null
                  ? '还没有进行中的计划'
                  : '${activePlan.name} · 目标 '
                        '${activePlan.goalWeightKg.toStringAsFixed(1)} kg · '
                        '每周 ${activePlan.weeklyRateKg.abs().toStringAsFixed(2)} kg',
              onTap: () => context.push('/settings/plans'),
            ),
            SettingsTile(
              icon: Icons.flag_rounded,
              iconColor: t.featureTargets,
              title: '每日目标',
              subtitle: targets == null
                  ? '还没有设置'
                  : '${targets.calories} kcal · 蛋白 ${targets.proteinG.round()}g / '
                        '脂肪 ${targets.fatG.round()}g / 碳水 ${targets.carbsG.round()}g',
              onTap: () => context.push('/settings/targets'),
            ),
            SettingsTile(
              icon: Icons.timelapse_rounded,
              iconColor: t.featureFasting,
              title: '轻断食',
              subtitle: plan.enabled
                  ? '16:8 · ${formatHour(plan.startHour)}–'
                        '${formatHour(plan.endHour)} · ${plan.mealPlan.label}'
                  : '三餐模式',
              onTap: () => context.push('/settings/fasting'),
            ),
          ],
        ),
        SizedBox(height: t.space.xxl),
        const AppSectionTitle(title: '数据与工具'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.watch_rounded,
              iconColor: t.featureHealth,
              title: '健康数据',
              subtitle: demo ? '演示数据' : 'Health Connect / 健康通知 · 含基础代谢',
              onTap: () => context.push('/settings/health'),
            ),
            SettingsTile(
              icon: Icons.auto_awesome_rounded,
              iconColor: t.featureAi,
              title: 'AI 功能',
              subtitle: !aiConfig.enabled
                  ? 'AI 已关闭'
                  : switch (aiConfig.engine) {
                      AiEngine.local =>
                        local.isReady
                            ? '本地模型 · ${local.selectedTier.label} · ${local.selectedTier.supportsVision ? '离线识别' : '仅文字离线识别'}'
                            : local.supported
                            ? '本地模型 · 未就绪'
                            : '本地模型 · 当前设备不支持',
                      AiEngine.cloud =>
                        aiConfig.hasKey
                            ? '云端 API · ${aiConfig.model}'
                            : local.isReady
                            ? local.selectedTier.supportsVision
                                  ? '云端无 Key · 自动用本地 ${local.selectedTier.label}'
                                  : '云端无 Key · 本地 ${local.selectedTier.label} 仅文字'
                            : '演示模式 · 未配置 API Key',
                    },
              onTap: () => context.push('/settings/ai'),
            ),
            SettingsTile(
              icon: Icons.restaurant_menu_rounded,
              iconColor: t.accentStrong,
              title: '我的食物',
              subtitle: '管理自定义食物与 AI 识别菜品',
              onTap: () => context.push('/food/manage'),
            ),
          ],
        ),
        SizedBox(height: t.space.xxl),
        const AppSectionTitle(title: '备份与同步'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.backup_rounded,
              iconColor: t.featureBackup,
              title: '备份与恢复',
              subtitle: '导出 JSON 文件，或从备份导入',
              onTap: () => context.push('/settings/backup'),
            ),
            SettingsTile(
              icon: Icons.cloud_sync_rounded,
              iconColor: t.featureBackup,
              title: 'WebDAV 同步',
              subtitle: _webDavSubtitle(settings),
              onTap: () => context.push('/settings/sync'),
            ),
          ],
        ),
        SizedBox(height: t.space.xxl),
        const AppSectionTitle(title: '外观与通用'),
        const _AppearanceCard(),
        SizedBox(height: t.space.md),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.blur_on_rounded,
              iconColor: t.accentStrong,
              title: '关闭背景模糊',
              subtitle: '顶部和底栏改用纯色渐变，提升低端机流畅度',
              trailing: Switch(
                value: reduce,
                onChanged: (value) async {
                  reduceGlassNotifier.value = value;
                  await ref
                      .read(settingsRepositoryProvider)
                      .setReduceGlass(value);
                },
              ),
            ),
            SettingsTile(
              icon: Icons.notifications_none_rounded,
              iconColor: t.accentStrong,
              title: '提醒',
              subtitle: reminders.summary,
              onTap: () => context.push('/settings/reminders'),
            ),
            SettingsTile(
              icon: Icons.info_outline_rounded,
              iconColor: t.textSecondary,
              title: '关于轻卡',
              subtitle: 'v1.0.0 · 本地优先',
              onTap: () => _showAbout(context),
            ),
            SettingsTile(
              icon: Icons.delete_sweep_rounded,
              iconColor: t.warningStrong,
              title: '清空本机数据',
              subtitle: '删除记录、目标与设置，重新开始',
              onTap: () => _clearData(context, ref),
            ),
          ],
        ),
        SizedBox(height: t.space.xxl),
        Text(
          '食物库标注营养来源：成分表 / 精选 / 估算 / AI / 自定义\n健康数据优先读取 Health Connect',
          textAlign: TextAlign.center,
          style: t.text.caption.copyWith(height: 1.6),
        ),
      ],
    );
  }

  String _webDavSubtitle(Map<String, String> settings) {
    final configured = (settings[SettingsKeys.webdavUrl] ?? '')
        .trim()
        .isNotEmpty;
    if (!configured) return '多设备同步记录、体重与目标';
    final enabled = settings[SettingsKeys.webdavEnabled] == 'true';
    final lastSync = DateTime.tryParse(
      settings[SettingsKeys.webdavLastSyncAt] ?? '',
    );
    final status = enabled ? '已开启' : '仅手动同步';
    return lastSync == null
        ? '$status · 尚未同步'
        : '$status · 最近同步 ${formatDateTime(lastSync)}';
  }

  void _showAbout(BuildContext context) {
    final t = context.tokens;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: t.accentSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.eco_rounded, size: 21, color: t.accentStrong),
            ),
            SizedBox(width: t.space.sm),
            const Text('轻卡'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('v1.0.0', style: t.text.caption),
            SizedBox(height: t.space.md),
            Text('一个本地优先的每日热量、宏量营养与热量缺口记录工具。', style: t.text.body),
            SizedBox(height: t.space.md),
            Text(
              '食物库：基础食材来自《中国食物成分表（第6版）》公开整理数据，其余为自建菜品与家常份量估算，界面会标注营养来源。\n'
              '健康数据：Health Connect（步数、活动热量、基础代谢）；也可从华为运动健康等健康通知读取。\n'
              'AI 功能：可配置 DeepSeek / OpenAI 兼容端点，用于拍照识别、一句话记录、下一餐推荐、每日文案和每日目标计划；没有 API Key 时可下载本地模型离线识别。',
              style: t.text.caption.copyWith(height: 1.6),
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
      message: '会删除资料、目标、饮食记录、体重、健康缓存、设置和已下载的本地模型文件，并重新载入食物库。此操作无法撤销。',
      confirmLabel: '清空',
      destructive: true,
    );
    if (!ok) return;
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(settingsRepositoryProvider).clearAllData();
      await ref.read(aiServiceProvider).clearApiKey();
      await ref.read(localModelProvider.notifier).resetAll();
      await ref.read(notificationHealthServiceProvider).clear();
      ref.invalidate(profileProvider);
      ref.invalidate(targetsProvider);
      ref.invalidate(settingsProvider);
      ref.invalidate(foodsProvider);
      ref.invalidate(weightLogsProvider);
      ref.invalidate(todayEntriesProvider);
      ref.invalidate(todayHealthProvider);
      ref.invalidate(healthStatusProvider);
      ref.invalidate(notificationHealthStateProvider);
      ref.invalidate(reminderPermissionProvider);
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

class _AppearanceCard extends ConsumerWidget {
  const _AppearanceCard();

  static const _modes = [
    (ThemeMode.system, '跟随系统'),
    (ThemeMode.light, '浅色'),
    (ThemeMode.dark, '深色'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final prefs = ref.watch(uiPreferencesProvider);
    final labels = {for (final (mode, label) in _modes) mode: label};
    return BentoCard(
      padding: EdgeInsets.all(t.space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('主题', style: t.text.bodyStrong)),
              Text(labels[prefs.themeMode] ?? '', style: t.text.caption),
            ],
          ),
          SizedBox(height: t.space.sm),
          AppSegmentedControl<ThemeMode>(
            values: _modes.map((entry) => entry.$1).toList(),
            selected: prefs.themeMode,
            labelOf: (mode) => labels[mode] ?? '',
            onChanged: (mode) =>
                ref.read(uiPreferencesProvider.notifier).setThemeMode(mode),
          ),
          SizedBox(height: t.space.md),
          Container(height: t.space.hairline, color: t.divider),
          SizedBox(height: t.space.md),
          Row(
            children: [
              Text('强调色', style: t.text.bodyStrong),
              const Spacer(),
              Text(prefs.accentLabel, style: t.text.caption),
            ],
          ),
          SizedBox(height: t.space.sm),
          const AccentPicker(),
        ],
      ),
    );
  }
}
