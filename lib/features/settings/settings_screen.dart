import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/widgets/accent_picker.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/app_tag.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final profile = ref.watch(profileProvider).value;
    final targets = ref.watch(macroTargetsProvider);
    final settings = ref.watch(settingsProvider).value ?? const {};
    final aiConfig = ref.watch(aiConfigProvider).value ?? AiConfig.defaults;
    final plan = ref.watch(fastingPlanProvider);
    final demo = settings[SettingsKeys.demoHealth] != 'false';
    final reduce = settings[SettingsKeys.reduceGlass] == 'true';

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: pagePaddingFor(context),
      children: [
        Text('我的', style: t.text.pageTitle),
        SizedBox(height: t.space.xxs),
        Text('本地优先 · 数据默认只在这台手机上', style: t.text.caption),
        SizedBox(height: t.space.md),
        AppCard(
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.accentSoft,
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
                    Text('轻卡用户', style: t.text.cardTitle),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      profile == null
                          ? '完善资料后开始记录'
                          : '目标 ${profile.goalWeightKg.toStringAsFixed(1)} kg · '
                                '每周 ${profile.weeklyRateKg.abs().toStringAsFixed(2)} kg',
                      style: t.text.caption,
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              AppIconButton(
                icon: Icons.edit_rounded,
                size: 38,
                iconSize: 18,
                filled: true,
                tooltip: '编辑资料',
                onTap: () => context.push('/settings/profile'),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.lg),
        const SectionHeader(title: '目标'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.flag_rounded,
              title: '每日目标',
              subtitle: targets == null
                  ? '还没有设置'
                  : '${targets.calories} kcal · 蛋白 ${targets.proteinG.round()}g / '
                        '脂肪 ${targets.fatG.round()}g / 碳水 ${targets.carbsG.round()}g',
              onTap: () => context.push('/settings/targets'),
            ),
          ],
        ),
        SizedBox(height: t.space.lg),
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
                  ? '${plan.protocol} · ${formatHour(plan.startHour)}–'
                        '${formatHour(plan.endHour)}'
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
        SizedBox(height: t.space.lg),
        const SectionHeader(title: '外观'),
        const _AppearanceCard(),
        SizedBox(height: t.space.lg),
        const SectionHeader(title: '通用'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.blur_on_rounded,
              title: '降低透明效果',
              subtitle: '关闭导航栏模糊，提升低端机流畅度',
              trailing: Switch(
                value: reduce,
                onChanged: (value) async {
                  reduceGlassNotifier.value = value;
                  await ref
                      .read(databaseProvider)
                      .setSetting(SettingsKeys.reduceGlass, value.toString());
                },
              ),
            ),
            SettingsTile(
              icon: Icons.notifications_none_rounded,
              title: '提醒',
              subtitle: '喝水、吃饭和断食窗口提醒',
              trailing: AppTag(
                label: '后续版本',
                foreground: t.textSecondary,
                background: t.cardMuted,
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
              iconColor: t.warningStrong,
              onTap: () => _clearData(context, ref),
            ),
          ],
        ),
        SizedBox(height: t.space.xl),
        Text(
          '食物数据来自自建中餐库与公开许可来源\n健康数据优先读取 Health Connect',
          textAlign: TextAlign.center,
          style: t.text.caption.copyWith(height: 1.6),
        ),
        SizedBox(height: t.space.sm),
      ],
    );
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
              '食物库：自建中餐菜品与 USDA / 台湾食药署等公开许可来源整理。\n'
              '健康数据：Health Connect（步数、活动热量）。\n'
              'AI 识别：可配置任意 OpenAI 兼容的视觉模型。',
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
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('外观模式', style: t.text.bodyStrong),
          SizedBox(height: t.space.sm),
          _ThemeModeSelector(
            selected: prefs.themeMode,
            onSelect: (mode) =>
                ref.read(uiPreferencesProvider.notifier).setThemeMode(mode),
          ),
          SizedBox(height: t.space.lg),
          Divider(height: 1, color: t.divider),
          SizedBox(height: t.space.lg),
          Row(
            children: [
              Text('强调色', style: t.text.bodyStrong),
              const Spacer(),
              Text(prefs.accentLabel, style: t.text.caption),
            ],
          ),
          SizedBox(height: t.space.md),
          const AccentPicker(),
        ],
      ),
    );
  }
}

class _ThemeModeSelector extends StatelessWidget {
  const _ThemeModeSelector({required this.selected, required this.onSelect});

  final ThemeMode selected;
  final ValueChanged<ThemeMode> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      height: 40,
      padding: EdgeInsets.all(t.space.xxxs),
      decoration: BoxDecoration(
        color: t.cardMuted,
        borderRadius: BorderRadius.circular(t.radii.pill),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (mode, label) in _AppearanceCard._modes)
            Expanded(
              child: PressableScale(
                onTap: () => onSelect(mode),
                scale: 0.96,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: mode == selected ? t.card : Colors.transparent,
                    borderRadius: BorderRadius.circular(t.radii.pill),
                    boxShadow: mode == selected ? t.shadows.soft : null,
                  ),
                  child: Text(
                    label,
                    style: t.text.captionStrong.copyWith(
                      color: mode == selected
                          ? t.accentStrong
                          : t.textSecondary,
                      fontWeight: mode == selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
