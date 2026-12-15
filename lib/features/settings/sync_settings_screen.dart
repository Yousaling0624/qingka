import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/services/webdav_client.dart';
import '../../core/services/webdav_config.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import '../../core/utils/dates.dart';

enum _TestStatus { idle, testing, success, failure }

class SyncSettingsScreen extends ConsumerStatefulWidget {
  const SyncSettingsScreen({super.key});

  @override
  ConsumerState<SyncSettingsScreen> createState() => _SyncSettingsScreenState();
}

class _SyncSettingsScreenState extends ConsumerState<SyncSettingsScreen> {
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _path = TextEditingController();
  bool _loaded = false;
  bool _enabled = false;
  bool _saving = false;
  bool _testing = false;
  _TestStatus _testStatus = _TestStatus.idle;
  String _testError = '';

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    _path.dispose();
    super.dispose();
  }

  void _load(WebDavConfig config) {
    if (_loaded) return;
    _url.text = config.baseUrl;
    _username.text = config.username;
    _password.text = config.password;
    _path.text = config.remotePath;
    _enabled = config.enabled;
    _loaded = true;
  }

  WebDavConfig _currentConfig() => WebDavConfig(
    baseUrl: normalizeWebDavBaseUrl(_url.text),
    username: _username.text.trim(),
    password: _password.text,
    remotePath: normalizeWebDavRemotePath(_path.text),
    enabled: _enabled,
  );

  void _markConfigChanged() {
    setState(() {
      _testStatus = _TestStatus.idle;
      _testError = '';
    });
  }

  void _failTest(String message) {
    setState(() {
      _testStatus = _TestStatus.failure;
      _testError = message;
    });
    showAppSnack(context, message, error: true);
  }

  Future<void> _test() async {
    if (_testing) return;
    final config = _currentConfig();
    if (config.normalizedBaseUrl.isEmpty) {
      _failTest('请填写 WebDAV 服务器地址');
      return;
    }
    if (!isSupportedWebDavUrl(config.normalizedBaseUrl)) {
      _failTest('服务器地址需以 http:// 或 https:// 开头');
      return;
    }
    setState(() {
      _testing = true;
      _testStatus = _TestStatus.testing;
      _testError = '';
    });
    try {
      await ref.read(webDavClientProvider).testConnection(config);
      if (!mounted) return;
      setState(() => _testStatus = _TestStatus.success);
      showAppSnack(context, '连接成功，可以开始同步');
    } on WebDavException catch (e) {
      if (!mounted) return;
      setState(() {
        _testStatus = _TestStatus.failure;
        _testError = e.message;
      });
      showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testStatus = _TestStatus.failure;
        _testError = '$e';
      });
      showAppSnack(context, '连接失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final config = _currentConfig();
    if (config.enabled && config.normalizedBaseUrl.isEmpty) {
      showAppSnack(context, '启用自动同步前请先填写 WebDAV 服务器地址', error: true);
      return;
    }
    if (config.normalizedBaseUrl.isNotEmpty &&
        !isSupportedWebDavUrl(config.normalizedBaseUrl)) {
      showAppSnack(context, '服务器地址需以 http:// 或 https:// 开头', error: true);
      return;
    }

    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final previous = await ref.read(webDavConfigProvider.future);
      await ref.read(webDavConfigStoreProvider).save(config);
      if (previous.remoteKey != config.remoteKey) {
        // A different server/folder must not merge against the old base.
        await ref.read(syncBaseStoreProvider).clear();
      }
      ref.invalidate(webDavConfigProvider);
      ref.invalidate(settingsProvider);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('WebDAV 配置已保存')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '保存失败：$e', error: true);
    }
  }

  Future<void> _syncNow() async {
    final notifier = ref.read(webDavSyncProvider.notifier);
    final outcome = await notifier.syncNow();
    if (!mounted) return;
    final state = ref.read(webDavSyncProvider);
    if (outcome == null) {
      final error = state.error;
      if (error != null) showAppSnack(context, error, error: true);
      return;
    }
    if (outcome.nothingToSync) {
      showAppSnack(context, '还没有可同步的数据');
    } else if (outcome.changedLocal && outcome.changedRemote) {
      showAppSnack(context, '同步完成，已合并本机与云端的数据');
    } else if (outcome.changedLocal) {
      showAppSnack(context, '同步完成，已从云端更新本机数据');
    } else if (outcome.changedRemote) {
      showAppSnack(context, '同步完成，已上传本机数据');
    } else {
      showAppSnack(context, '已是最新，无需同步');
    }
  }

  String get _statusLabel => switch (_testStatus) {
    _TestStatus.idle => '未测试',
    _TestStatus.testing => '测试中…',
    _TestStatus.success => '连接成功',
    _TestStatus.failure => '失败',
  };

  Color _statusColor(AppTokens t) => switch (_testStatus) {
    _TestStatus.success => t.accentStrong,
    _TestStatus.failure => t.warningStrong,
    _ => t.textSecondary,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final configAsync = ref.watch(webDavConfigProvider);
    final settings = ref.watch(settingsProvider).value ?? const {};
    final syncState = ref.watch(webDavSyncProvider);
    if (configAsync.hasValue) {
      _load(configAsync.value!);
    }
    if (configAsync.isLoading && !_loaded) {
      return AppDetailScaffold(
        title: 'WebDAV 同步',
        onBack: () => context.pop(),
        children: [
          Padding(
            padding: EdgeInsets.symmetric(vertical: t.space.xxl),
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: t.accentStrong,
              ),
            ),
          ),
        ],
      );
    }
    if (configAsync.hasError && !_loaded) {
      return AppDetailScaffold(
        title: 'WebDAV 同步',
        onBack: () => context.pop(),
        children: [
          AppCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('读取同步配置失败', style: t.text.cardTitle),
                SizedBox(height: t.space.sm),
                Text(
                  '${configAsync.error}',
                  textAlign: TextAlign.center,
                  style: t.text.caption,
                ),
                SizedBox(height: t.space.lg),
                PillButton(
                  label: '重试',
                  style: PillButtonStyle.primary,
                  onPressed: () => ref.invalidate(webDavConfigProvider),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final lastSync = DateTime.tryParse(
      settings[SettingsKeys.webdavLastSyncAt] ?? '',
    );
    final lastSyncLabel = lastSync == null
        ? '尚未同步'
        : '最近同步：${formatDateTime(lastSync)}';

    return AppDetailScaffold(
      title: 'WebDAV 同步',
      onBack: () => context.pop(),
      bottomBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_testStatus == _TestStatus.failure) ...[
            InlineNotice(
              message: _testError,
              icon: Icons.error_outline_rounded,
              color: t.warningStrong,
            ),
            SizedBox(height: t.space.sm),
          ],
          Row(
            children: [
              Expanded(
                flex: 3,
                child: PillButton(
                  label: '测试连接',
                  style: PillButtonStyle.secondary,
                  height: AppMetrics.primaryButtonHeight,
                  loading: _testing,
                  onPressed: _testing || _saving ? null : _test,
                ),
              ),
              SizedBox(width: t.space.md),
              Expanded(
                flex: 2,
                child: Text(
                  _statusLabel,
                  textAlign: TextAlign.right,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.caption.copyWith(color: _statusColor(t)),
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.sm),
          PillButton(
            label: '保存',
            style: PillButtonStyle.primary,
            height: AppMetrics.primaryButtonHeight,
            expand: true,
            loading: _saving,
            onPressed: _saving || _testing ? null : _save,
          ),
        ],
      ),
      children: [
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.cloud_sync_rounded,
              iconColor: t.featureBackup,
              title: '自动同步',
              subtitle: '打开 App、回到前台及运行期间定时同步',
              trailing: FeatureSwitch(
                value: _enabled,
                color: t.featureBackup,
                onChanged: (value) {
                  setState(() {
                    _enabled = value;
                    _testStatus = _TestStatus.idle;
                    _testError = '';
                  });
                },
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.lg),
        const AppSectionTitle(
          title: '连接',
          subtitle: '支持 Nextcloud、坚果云等 WebDAV 服务',
        ),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _SyncEditRow(
                label: '服务器地址',
                controller: _url,
                hintText: 'https://dav.example.com/dav/',
                keyboardType: TextInputType.url,
                onChanged: (_) => _markConfigChanged(),
              ),
              _rowDivider(t),
              _SyncEditRow(
                label: '用户名',
                controller: _username,
                hintText: '可留空',
                onChanged: (_) => _markConfigChanged(),
              ),
              _rowDivider(t),
              _SyncEditRow(
                label: '密码',
                controller: _password,
                hintText: '应用密码',
                masked: true,
                onChanged: (_) => _markConfigChanged(),
              ),
              _rowDivider(t),
              _SyncEditRow(
                label: '远程目录',
                controller: _path,
                hintText: WebDavConfig.defaultRemotePath,
                onChanged: (_) => _markConfigChanged(),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.md),
        const InlineNotice(
          message:
              '密码仅保存在本机安全存储，不会写入数据库或备份；同步文件本身不加密，请使用 HTTPS 和受信任的 WebDAV 服务。',
          icon: Icons.lock_outline_rounded,
        ),
        if (_url.text.trim().toLowerCase().startsWith('http://')) ...[
          SizedBox(height: t.space.sm),
          const InlineNotice(
            message: '当前使用 http，账号密码和同步数据会以明文传输；建议仅用于本机或可信局域网。',
            icon: Icons.warning_amber_rounded,
          ),
        ],
        SizedBox(height: t.space.lg),
        const AppSectionTitle(title: '同步'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.sync_rounded,
              iconColor: t.accentStrong,
              title: '立即同步',
              subtitle: syncState.error ?? lastSyncLabel,
              trailing: syncState.syncing
                  ? _spinner(t)
                  : Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: t.textTertiary,
                    ),
              onTap: syncState.syncing ? null : _syncNow,
            ),
          ],
        ),
        SizedBox(height: t.space.md),
        Padding(
          padding: EdgeInsets.only(left: t.space.xxs),
          child: Text(
            '同步内容：资料、目标、食物、饮食记录、体重、断食、计划和可同步设置；'
            'AI Key、提醒、健康授权和本机缓存不会上传。',
            style: t.text.caption.copyWith(height: 1.5),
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

Widget _rowDivider(AppTokens t) => Container(
  height: t.space.hairline,
  margin: EdgeInsets.symmetric(horizontal: t.space.lg),
  color: t.divider,
);

class _SyncEditRow extends StatefulWidget {
  const _SyncEditRow({
    required this.label,
    required this.controller,
    this.hintText,
    this.keyboardType,
    this.masked = false,
    this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final String? hintText;
  final TextInputType? keyboardType;
  final bool masked;
  final ValueChanged<String>? onChanged;

  @override
  State<_SyncEditRow> createState() => _SyncEditRowState();
}

class _SyncEditRowState extends State<_SyncEditRow> {
  final FocusNode _focusNode = FocusNode();
  bool _editing = false;
  bool _revealed = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_handleFocusChange);
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_handleFocusChange)
      ..dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (_focusNode.hasFocus || !_editing) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focusNode.hasFocus || !_editing) return;
      setState(() => _editing = false);
    });
  }

  void _startEditing() {
    if (_editing) return;
    setState(() => _editing = true);
  }

  void _finishEditing() {
    _focusNode.unfocus();
    if (!mounted || !_editing) return;
    setState(() => _editing = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return _editing ? _buildEditor(t) : _buildValue(t);
  }

  Widget _buildValue(AppTokens t) {
    final value = widget.controller.text;
    final empty = value.trim().isEmpty;
    final display = widget.masked
        ? (empty ? '未填写' : (_revealed ? value : '••••••'))
        : (empty ? (widget.hintText ?? '') : value);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _startEditing,
      child: Container(
        constraints: const BoxConstraints(minHeight: AppMetrics.inputRowHeight),
        padding: EdgeInsets.symmetric(
          horizontal: t.space.lg,
          vertical: t.space.xs,
        ),
        child: Row(
          children: [
            Text(widget.label, style: t.text.caption),
            SizedBox(width: t.space.md),
            Expanded(
              child: Text(
                display,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: t.text.body.copyWith(
                  color: empty ? t.textSecondary : t.textPrimary,
                ),
              ),
            ),
            if (widget.masked) ...[
              SizedBox(width: t.space.xs),
              _RowIconButton(
                icon: _revealed
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_rounded,
                label: _revealed ? '隐藏密码' : '显示密码',
                onTap: () => setState(() => _revealed = !_revealed),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEditor(AppTokens t) {
    return Container(
      constraints: const BoxConstraints(minHeight: AppMetrics.inputRowHeight),
      padding: EdgeInsets.symmetric(
        horizontal: t.space.lg,
        vertical: t.space.xs,
      ),
      child: TextFieldTapRegion(
        child: Row(
          children: [
            Text(widget.label, style: t.text.caption),
            SizedBox(width: t.space.md),
            Expanded(
              child: TextField(
                controller: widget.controller,
                focusNode: _focusNode,
                autofocus: true,
                obscureText: widget.masked && !_revealed,
                keyboardType: widget.keyboardType,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                textAlign: TextAlign.right,
                style: t.text.body.copyWith(color: t.textPrimary),
                cursorColor: t.accentStrong,
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minHeight: 0),
                  hintText: widget.hintText,
                  hintStyle: t.text.body.copyWith(color: t.textTertiary),
                ),
                onChanged: widget.onChanged,
                onSubmitted: (_) => _finishEditing(),
                onTapOutside: (_) => _finishEditing(),
              ),
            ),
            if (widget.masked) ...[
              SizedBox(width: t.space.xs),
              _RowIconButton(
                icon: _revealed
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_rounded,
                label: _revealed ? '隐藏密码' : '显示密码',
                onTap: () => setState(() => _revealed = !_revealed),
              ),
            ],
            SizedBox(width: t.space.xxs),
            _RowIconButton(
              icon: Icons.check_rounded,
              label: '完成编辑',
              color: t.accentStrong,
              onTap: _finishEditing,
            ),
          ],
        ),
      ),
    );
  }
}

class _RowIconButton extends StatelessWidget {
  const _RowIconButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: PressableScale(
        onTap: onTap,
        child: SizedBox(
          width: AppSpacing.s40,
          height: AppSpacing.s40,
          child: Icon(
            icon,
            size: AppSpacing.s18,
            color: color ?? t.textSecondary,
          ),
        ),
      ),
    );
  }
}
