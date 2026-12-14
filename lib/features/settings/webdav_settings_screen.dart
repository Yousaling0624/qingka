import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/services/backup_codec.dart';
import '../../core/services/webdav_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

class WebDavSettingsScreen extends ConsumerStatefulWidget {
  const WebDavSettingsScreen({super.key});

  @override
  ConsumerState<WebDavSettingsScreen> createState() =>
      _WebDavSettingsScreenState();
}

class _WebDavSettingsScreenState extends ConsumerState<WebDavSettingsScreen> {
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _loaded = false;
  bool _obscure = true;
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final config = await ref.read(webDavConfigProvider.future);
      if (!mounted) return;
      _url.text = config.url;
      _username.text = config.username;
      _password.text = config.password;
    } catch (_) {
      // Show empty fields when the config cannot be read.
    }
    if (!mounted) return;
    setState(() => _loaded = true);
  }

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  WebDavConfig _currentConfig() {
    final url = normalizeWebDavUrl(_url.text);
    final uri = Uri.tryParse(url);
    if (url.isEmpty ||
        uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw WebDavException('WebDAV 地址需以 http:// 或 https:// 开头');
    }
    return WebDavConfig(
      url: url,
      username: _username.text.trim(),
      password: _password.text,
    );
  }

  Future<void> _save({bool silent = false}) async {
    final config = _currentConfig();
    await ref
        .read(webDavServiceProvider)
        .saveConfig(ref.read(databaseProvider), config);
    ref.invalidate(webDavConfigProvider);
    ref.invalidate(settingsProvider);
    if (!silent && mounted) {
      showAppSnack(context, 'WebDAV 设置已保存');
    }
  }

  Future<void> _run(String name, Future<void> Function() action) async {
    if (_busy != null) return;
    setState(() => _busy = name);
    try {
      await action();
    } on WebDavException catch (e) {
      if (mounted) showAppSnack(context, e.message, error: true);
    } on BackupException catch (e) {
      if (mounted) showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (mounted) showAppSnack(context, '操作失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _test() => _run('test', () async {
    final config = _currentConfig();
    final message = await ref
        .read(webDavServiceProvider)
        .testConnection(config);
    if (mounted) showAppSnack(context, message);
  });

  Future<void> _upload() => _run('upload', () async {
    final config = _currentConfig();
    final service = ref.read(webDavServiceProvider);
    final db = ref.read(databaseProvider);
    await service.saveConfig(db, config);
    final data = await ref.read(backupServiceProvider).exportData();
    final content = const JsonEncoder.withIndent('  ').convert(data);
    final name = await service.uploadBackup(config, content);
    final now = DateTime.now().toIso8601String();
    await db.setSettings({
      SettingsKeys.webDavLastSyncAt: now,
      SettingsKeys.lastBackupAt: now,
    });
    ref.invalidate(webDavConfigProvider);
    ref.invalidate(settingsProvider);
    if (mounted) showAppSnack(context, '已上传云端备份：$name');
  });

  Future<void> _restoreLatest() => _run('restore', () async {
    final config = _currentConfig();
    final service = ref.read(webDavServiceProvider);
    final db = ref.read(databaseProvider);
    await service.saveConfig(db, config);
    final latest = await service.latestBackup(config);
    if (latest == null) {
      if (mounted) showAppSnack(context, '云端还没有备份文件，先上传一次吧');
      return;
    }
    final content = await service.downloadBackup(config, latest.name);
    final payload = BackupCodec.decode(content);
    if (!mounted) return;
    final ok = await _confirmRestore(payload, latest.name);
    if (!ok || !mounted) return;
    await ref.read(backupServiceProvider).importFromJson(content);
    _invalidateAfterRestore();
    if (!mounted) return;
    context.go('/');
    showAppSnack(context, '已从云端备份恢复');
  });

  Future<bool> _confirmRestore(BackupPayload payload, String fileName) async {
    final t = context.tokens;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('从云端恢复并覆盖本机数据？'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('文件：$fileName', style: t.text.caption),
              if (payload.exportedAt != null) ...[
                SizedBox(height: t.space.xs),
                Text(
                  '备份时间：${formatDateTime(payload.exportedAt!)}',
                  style: t.text.caption,
                ),
              ],
              SizedBox(height: t.space.sm),
              Text(
                '饮食记录 ${payload.entries.length} 条、体重 ${payload.weights.length} 次、'
                '食物 ${payload.foods.length} 种、食谱 ${payload.recipes.length} 个',
                style: t.text.body,
              ),
              SizedBox(height: t.space.md),
              Text(
                '当前资料、目标、记录和设置会被替换；API Key 与 WebDAV 密码不在备份里，需要重新填写。',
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
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  void _invalidateAfterRestore() {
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
    ref.invalidate(recipesProvider);
    ref.invalidate(webDavConfigProvider);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final settings = ref.watch(settingsProvider).value ?? const {};
    final lastSync = DateTime.tryParse(
      settings[SettingsKeys.webDavLastSyncAt] ?? '',
    );
    return AppDetailScaffold(
      title: 'WebDAV 备份',
      subtitle: '可选：备份到你自己的 WebDAV 目录',
      onBack: () => context.pop(),
      bottomBar: PillButton(
        label: '保存设置',
        icon: Icons.check_rounded,
        style: PillButtonStyle.primary,
        expand: true,
        loading: _busy == 'save',
        onPressed: _loaded && _busy == null
            ? () => _run('save', () => _save())
            : null,
      ),
      children: [
        Row(
          children: [
            Icon(
              Icons.lock_outline_rounded,
              size: AppMetrics.iconGlyphSize,
              color: t.textSecondary,
            ),
            SizedBox(width: t.space.xs),
            Expanded(
              child: Text(
                '适用于坚果云、Nextcloud、群晖等 WebDAV 服务；密码只保存在系统安全存储，不写入备份文件。',
                style: t.text.caption.copyWith(height: 1.5),
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.lg),
        const AppSectionTitle(title: '服务器'),
        AppCard(
          child: _loaded
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _labeledField(
                      label: 'WebDAV 地址',
                      child: TextField(
                        controller: _url,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          hintText: 'https://dav.example.com/qingka/',
                        ),
                      ),
                    ),
                    SizedBox(height: t.space.sm),
                    Text(
                      '填写目标目录的完整地址，末尾建议带 /；上传时会自动创建该目录。',
                      style: t.text.caption,
                    ),
                    SizedBox(height: t.space.md),
                    _labeledField(
                      label: '用户名',
                      child: TextField(
                        controller: _username,
                        autocorrect: false,
                        decoration: const InputDecoration(hintText: '账号或邮箱'),
                      ),
                    ),
                    SizedBox(height: t.space.md),
                    _labeledField(
                      label: '密码 / 应用密码',
                      child: TextField(
                        controller: _password,
                        obscureText: _obscure,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          hintText: '只保存在系统安全存储',
                          suffixIcon: IconButton(
                            tooltip: _obscure ? '显示密码' : '隐藏密码',
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                            icon: Icon(
                              _obscure
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : Padding(
                  padding: EdgeInsets.symmetric(vertical: t.space.lg),
                  child: Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: t.accentStrong,
                    ),
                  ),
                ),
        ),
        SizedBox(height: t.space.gap),
        const AppSectionTitle(title: '备份操作'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.wifi_tethering_rounded,
              iconColor: t.accentStrong,
              title: '测试连接',
              subtitle: '验证地址、账号与目录是否可用',
              trailing: _busy == 'test' ? _spinner(t) : null,
              onTap: _loaded && _busy == null ? _test : null,
            ),
            SettingsTile(
              icon: Icons.cloud_upload_outlined,
              iconColor: t.featureBackup,
              title: '上传备份到云端',
              subtitle: '生成完整 JSON 备份（含食谱，不含密钥）',
              trailing: _busy == 'upload' ? _spinner(t) : null,
              onTap: _loaded && _busy == null ? _upload : null,
            ),
            SettingsTile(
              icon: Icons.cloud_download_outlined,
              iconColor: t.featureDanger,
              title: '从云端恢复最近备份',
              subtitle: '下载最新备份并覆盖本机数据',
              trailing: _busy == 'restore' ? _spinner(t) : null,
              onTap: _loaded && _busy == null ? _restoreLatest : null,
            ),
          ],
        ),
        SizedBox(height: t.space.md),
        Padding(
          padding: EdgeInsets.only(left: t.space.xxs),
          child: Text(
            lastSync == null
                ? '最近云端备份：从未'
                : '最近云端备份：${formatDateTime(lastSync)}',
            style: t.text.caption,
          ),
        ),
        SizedBox(height: t.space.gap),
        BentoCard(
          child: Text(
            '云端目录下会按时间保留 qingka-backup-YYYYMMDD-HHmmss.json 文件；'
            '恢复时会使用文件名按时间排序的最新一份。',
            style: t.text.caption.copyWith(height: 1.5),
          ),
        ),
      ],
    );
  }

  Widget _labeledField({required String label, required Widget child}) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: t.text.captionStrong),
        SizedBox(height: t.space.xs),
        child,
      ],
    );
  }

  Widget _spinner(AppTokens t) => SizedBox(
    width: 18,
    height: 18,
    child: CircularProgressIndicator(strokeWidth: 2, color: t.accentStrong),
  );
}
