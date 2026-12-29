import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/repositories/settings_repository.dart';
import '../../core/services/backup_codec.dart';
import '../../core/services/training_export_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/common.dart';

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  bool _exporting = false;
  bool _importing = false;
  bool _exportingTraining = false;

  Future<void> _exportTraining() async {
    if (_exportingTraining) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _exportingTraining = true);
    try {
      final result = await ref
          .read(trainingExportServiceProvider)
          .shareDatasetZip();
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '微调数据包已生成：导出 ${result.recordCount} 条记录、'
            '${result.photoCount} 张照片，请在分享面板里保存',
          ),
        ),
      );
    } on TrainingExportException catch (e) {
      if (!mounted) return;
      showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '导出微调数据集失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _exportingTraining = false);
    }
  }

  Future<void> _export() async {
    if (_exporting) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _exporting = true);
    try {
      await ref.read(backupServiceProvider).shareBackup();
      await ref.read(settingsRepositoryProvider).markBackupExported();
      ref.invalidate(settingsProvider);
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('备份文件已生成，请在分享面板里保存')),
      );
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
    final errorColor = context.tokens.warningStrong;
    PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        dialogTitle: '选择轻卡备份',
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('无法打开文件选择器：$e'), backgroundColor: errorColor),
      );
      return;
    }
    if (file == null) return;
    String content;
    try {
      content = utf8.decode(await file.readAsBytes());
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('读取文件失败：$e'), backgroundColor: errorColor),
      );
      return;
    }
    if (content.isEmpty) {
      messenger.showSnackBar(
        SnackBar(content: const Text('没有读到文件内容'), backgroundColor: errorColor),
      );
      return;
    }

    BackupPayload payload;
    try {
      payload = BackupCodec.decode(content);
    } on BackupException catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: errorColor),
      );
      return;
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('无法读取备份：$e'), backgroundColor: errorColor),
      );
      return;
    }

    if (!mounted) return;
    final ok = await _confirmImport(payload);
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
      ref.invalidate(goalMilestonesProvider);
      ref.invalidate(todayEntriesProvider);
      ref.invalidate(todayHealthProvider);
      ref.invalidate(sevenDayAverageProvider);
      ref.invalidate(daySummariesProvider);
      ref.invalidate(aiConfigProvider);
      if (!mounted) return;
      setState(() => _importing = false);
      router.go('/');
      messenger.showSnackBar(const SnackBar(content: Text('备份已导入')));
    } on BackupException catch (e) {
      if (!mounted) return;
      setState(() => _importing = false);
      messenger.showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: errorColor),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _importing = false);
      messenger.showSnackBar(
        SnackBar(content: Text('导入失败：$e'), backgroundColor: errorColor),
      );
    }
  }

  Future<bool> _confirmImport(BackupPayload payload) async {
    final t = context.tokens;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('导入并覆盖本机数据？'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (payload.exportedAt != null) ...[
                Text(
                  '备份时间：${formatDateTime(payload.exportedAt!)}',
                  style: t.text.caption,
                ),
                SizedBox(height: t.space.xs),
              ],
              Text(
                '饮食记录 ${payload.entries.length} 条、体重 ${payload.weights.length} 次、食物 ${payload.foods.length} 种',
                style: t.text.body,
              ),
              SizedBox(height: t.space.md),
              Text(
                '当前资料、目标、记录和设置会被替换；API Key 不在备份里，导入后需要重新填写。',
                style: t.text.caption.copyWith(
                  color: t.warningStrong,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: t.warningStrong,
              foregroundColor: t.onAccent,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final settings = ref.watch(settingsProvider).value ?? const {};
    final lastBackup = DateTime.tryParse(
      settings[SettingsKeys.lastBackupAt] ?? '',
    );

    return AppDetailScaffold(
      title: '备份与恢复',
      onBack: () => context.pop(),
      children: [
        Padding(
          padding: EdgeInsets.only(left: t.space.xxs),
          child: Row(
            children: [
              Icon(
                Icons.lock_outline_rounded,
                size: AppMetrics.iconGlyphSize,
                color: t.textSecondary,
              ),
              SizedBox(width: t.space.xs),
              Expanded(child: Text('数据只保存在你的手机，不上云', style: t.text.caption)),
            ],
          ),
        ),
        SizedBox(height: t.space.lg),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.ios_share_rounded,
              iconColor: t.featureBackup,
              title: '导出 JSON 备份',
              subtitle: '含记录、体重、目标，不含 API Key',
              trailing: _exporting ? _spinner(t) : null,
              onTap: _exporting ? null : _export,
            ),
            SettingsTile(
              icon: Icons.restore_rounded,
              iconColor: t.featureDanger,
              title: '从备份恢复',
              subtitle: '会覆盖现有数据',
              trailing: _importing ? _spinner(t) : null,
              onTap: _importing ? null : _import,
            ),
          ],
        ),
        SizedBox(height: t.space.lg),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.dataset_outlined,
              iconColor: t.accentStrong,
              title: '导出微调数据集（含照片 ZIP）',
              subtitle: '打包含照片的饮食记录、标准营养与图片，可用于本地模型 LoRA 训练',
              trailing: _exportingTraining ? _spinner(t) : null,
              onTap: _exportingTraining ? null : _exportTraining,
            ),
          ],
        ),
        SizedBox(height: t.space.md),
        Padding(
          padding: EdgeInsets.only(left: t.space.xxs),
          child: Text(
            lastBackup == null
                ? '最近备份：从未'
                : '最近备份：${formatDateTime(lastBackup)}',
            style: t.text.caption,
          ),
        ),
      ],
    );
  }

  Widget _spinner(AppTokens t) => SizedBox(
    width: 18,
    height: 18,
    child: CircularProgressIndicator(strokeWidth: 2, color: t.accentStrong),
  );
}
