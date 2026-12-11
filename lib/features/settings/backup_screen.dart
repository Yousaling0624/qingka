import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/services/backup_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/widgets/common.dart';

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  bool _exporting = false;
  bool _importing = false;

  Future<void> _export() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      await ref.read(backupServiceProvider).shareBackup();
      if (!mounted) return;
      showAppSnack(context, '备份文件已生成，请在分享面板里保存');
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '导出失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _import() async {
    if (_importing) return;
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        dialogTitle: '选择轻卡备份',
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('无法打开文件选择器：$e'), backgroundColor: AppColors.red),
      );
      return;
    }
    if (file == null) return;
    String? content;
    try {
      content = utf8.decode(await file.readAsBytes());
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('读取文件失败：$e'), backgroundColor: AppColors.red),
      );
      return;
    }
    if (content.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('没有读到文件内容'),
          backgroundColor: AppColors.red,
        ),
      );
      return;
    }

    if (!mounted) return;
    final ok = await confirmAction(
      context,
      title: '导入并覆盖本机数据？',
      message:
          '当前资料、目标、饮食记录、体重、健康缓存、食物库、断食记录和设置会被备份内容替换。API Key 不在备份里，导入后需要重新填写。',
      confirmLabel: '导入',
      destructive: true,
    );
    if (!ok) return;
    if (!mounted) return;

    setState(() => _importing = true);
    try {
      await ref.read(backupServiceProvider).importFromJson(content);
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
      if (!mounted) return;
      router.go('/');
      messenger.showSnackBar(const SnackBar(content: Text('备份已导入')));
    } on BackupException catch (e) {
      if (!mounted) return;
      setState(() => _importing = false);
      messenger.showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppColors.red),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _importing = false);
      messenger.showSnackBar(
        SnackBar(content: Text('导入失败：$e'), backgroundColor: AppColors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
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
                        '备份与恢复',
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
                      radius: AppRadii.r26,
                      tint: AppColors.mint,
                      padding: const EdgeInsets.all(AppSpacing.s22),
                      child: Column(
                        children: [
                          Container(
                            width: 62,
                            height: 62,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.mint.withValues(alpha: 0.12),
                              border: Border.all(
                                color: AppColors.mint.withValues(alpha: 0.22),
                              ),
                            ),
                            child: const Icon(
                              Icons.shield_rounded,
                              size: 28,
                              color: AppColors.mint,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s14),
                          const Text(
                            '把数据握在自己手里',
                            style: TextStyle(
                              fontSize: AppFontSizes.s18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s6),
                          const Text(
                            '导出为普通 JSON 文件，不依赖账号或云端。可以保存到网盘、电脑或另一台手机。',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: AppFontSizes.s11,
                              color: AppColors.muted,
                              height: 1.55,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    GlassCard(
                      radius: AppRadii.r24,
                      padding: const EdgeInsets.all(AppSpacing.s18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.ios_share_rounded,
                                size: 19,
                                color: AppColors.mint,
                              ),
                              SizedBox(width: AppSpacing.s9),
                              Text(
                                '导出备份',
                                style: TextStyle(
                                  fontSize: AppFontSizes.s15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.s8),
                          const Text(
                            '包含个人资料、每日目标、饮食记录、体重、健康缓存、食物库、断食记录和设置。AI API Key 不会写入备份。',
                            style: TextStyle(
                              fontSize: AppFontSizes.s10_5,
                              color: AppColors.muted,
                              height: 1.55,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s14),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: _exporting ? null : _export,
                              icon: _exporting
                                  ? const SizedBox(
                                      width: 17,
                                      height: 17,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.download_rounded,
                                      size: 18,
                                    ),
                              label: Text(_exporting ? '正在生成…' : '导出 JSON 备份'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    GlassCard(
                      radius: AppRadii.r24,
                      padding: const EdgeInsets.all(AppSpacing.s18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.restore_rounded,
                                size: 19,
                                color: AppColors.orange,
                              ),
                              SizedBox(width: AppSpacing.s9),
                              Text(
                                '从备份恢复',
                                style: TextStyle(
                                  fontSize: AppFontSizes.s15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.s8),
                          const Text(
                            '选择轻卡导出的 JSON 文件。导入会覆盖本机现有数据，请先导出当前数据留底。',
                            style: TextStyle(
                              fontSize: AppFontSizes.s10_5,
                              color: AppColors.muted,
                              height: 1.55,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s14),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _importing ? null : _import,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 46),
                              ),
                              icon: _importing
                                  ? const SizedBox(
                                      width: 17,
                                      height: 17,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.upload_file_rounded,
                                      size: 18,
                                    ),
                              label: Text(_importing ? '正在导入…' : '选择备份文件'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    const GlassCard(
                      radius: AppRadii.r20,
                      padding: EdgeInsets.all(AppSpacing.s15),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 17,
                            color: AppColors.muted,
                          ),
                          SizedBox(width: AppSpacing.s9),
                          Expanded(
                            child: Text(
                              '照片文件本身不会打包，记录里只保留照片路径；换机后照片预览可能失效，但营养记录不受影响。',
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
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
