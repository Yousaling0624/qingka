import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/services/ai_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

enum _TestStatus { idle, testing, success, failure }

class AiSettingsScreen extends ConsumerStatefulWidget {
  const AiSettingsScreen({super.key});

  @override
  ConsumerState<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends ConsumerState<AiSettingsScreen> {
  static const _presetBaseUrl =
      'https://dashscope.aliyuncs.com/compatible-mode/v1';
  static const _presets = ['qwen3-vl-plus', 'qwen3-vl-flash'];
  static const _customPreset = '__custom__';

  final _baseUrl = TextEditingController();
  final _model = TextEditingController();
  final _apiKey = TextEditingController();
  bool _loaded = false;
  bool _enabled = true;
  int _dailyLimit = AiConfig.defaults.dailyLimit;
  bool _saving = false;
  bool _testing = false;
  _TestStatus _testStatus = _TestStatus.idle;
  String _testError = '';

  @override
  void dispose() {
    _baseUrl.dispose();
    _model.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  void _load(AiConfig config) {
    if (_loaded) return;
    _baseUrl.text = config.baseUrl;
    _model.text = config.model;
    _apiKey.text = config.apiKey;
    _dailyLimit = config.dailyLimit.clamp(1, 200).toInt();
    _enabled = config.enabled;
    _loaded = true;
  }

  AiConfig _currentConfig() => AiConfig(
    baseUrl: _baseUrl.text.trim(),
    model: _model.text.trim(),
    apiKey: _apiKey.text.trim(),
    enabled: _enabled,
    dailyLimit: _dailyLimit,
  );

  bool _isHttpsUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme.toLowerCase() == 'https' &&
        uri.host.isNotEmpty;
  }

  String get _selectedPreset => _presets.contains(_model.text.trim())
      ? _model.text.trim()
      : _customPreset;

  String _presetLabel(String value) =>
      value == 'qwen3-vl-plus' ? 'Qwen3-VL-Plus' : 'Flash';

  String get _statusLabel => switch (_testStatus) {
    _TestStatus.idle => '未测试',
    _TestStatus.testing => '测试中…',
    _TestStatus.success => '连接成功',
    _TestStatus.failure => '失败：$_testError',
  };

  Color _statusColor(AppTokens t) => switch (_testStatus) {
    _TestStatus.success => t.accentStrong,
    _TestStatus.failure => t.warningStrong,
    _ => t.textSecondary,
  };

  void _markConfigChanged() {
    if (_testStatus == _TestStatus.idle) return;
    setState(() {
      _testStatus = _TestStatus.idle;
      _testError = '';
    });
  }

  void _stepDailyLimit(int delta) {
    final next = _dailyLimit + delta;
    if (next < 1 || next > 200) return;
    setState(() => _dailyLimit = next);
  }

  Future<void> _test() async {
    if (_testing) return;
    final config = _currentConfig();
    if (config.baseUrl.isNotEmpty && !_isHttpsUrl(config.baseUrl)) {
      setState(() {
        _testStatus = _TestStatus.failure;
        _testError = 'Base URL 必须使用 https://';
      });
      showAppSnack(context, 'Base URL 必须使用 https://', error: true);
      return;
    }
    setState(() {
      _testing = true;
      _testStatus = _TestStatus.testing;
      _testError = '';
    });
    try {
      await ref.read(aiServiceProvider).testConnection(_currentConfig());
      if (!mounted) return;
      setState(() => _testStatus = _TestStatus.success);
      showAppSnack(context, '连接成功，配置可用');
    } on AiException catch (e) {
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
    if (config.enabled && (config.baseUrl.isEmpty || config.model.isEmpty)) {
      showAppSnack(context, '请填写 Base URL 和模型名', error: true);
      return;
    }
    if (config.baseUrl.isNotEmpty && !_isHttpsUrl(config.baseUrl)) {
      showAppSnack(context, 'Base URL 必须使用 https://', error: true);
      return;
    }
    if (config.dailyLimit < 1 || config.dailyLimit > 200) {
      showAppSnack(context, '每日次数请在 1–200 之间', error: true);
      return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(aiServiceProvider)
          .saveConfig(config, ref.read(databaseProvider));
      ref.invalidate(aiConfigProvider);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('AI 配置已保存')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '保存失败：$e', error: true);
    }
  }

  void _applyPreset(String model) {
    setState(() {
      _baseUrl.text = _presetBaseUrl;
      _model.text = model;
      _testStatus = _TestStatus.idle;
      _testError = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final configAsync = ref.watch(aiConfigProvider);
    if (configAsync.hasValue) {
      _load(configAsync.value!);
    }
    if (configAsync.isLoading && !_loaded) {
      return AppDetailScaffold(
        title: 'AI 识别',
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
        title: 'AI 识别',
        onBack: () => context.pop(),
        children: [
          AppCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('读取 AI 配置失败', style: t.text.cardTitle),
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
                  onPressed: () => ref.invalidate(aiConfigProvider),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return AppDetailScaffold(
      title: 'AI 识别',
      onBack: () => context.pop(),
      bottomBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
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
              icon: Icons.auto_awesome_rounded,
              iconColor: t.featureAi,
              title: '启用拍照识别',
              subtitle: '未配置 Key 时使用演示结果',
              trailing: FeatureSwitch(
                value: _enabled,
                color: t.featureAi,
                onChanged: (value) => setState(() {
                  _enabled = value;
                  _testStatus = _TestStatus.idle;
                  _testError = '';
                }),
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.lg),
        const AppSectionTitle(title: '模型'),
        AppSegmentedControl<String>(
          values: _presets,
          selected: _selectedPreset,
          labelOf: _presetLabel,
          onChanged: _applyPreset,
        ),
        SizedBox(height: t.space.lg),
        const AppSectionTitle(title: '连接'),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _InlineEditRow(
                label: 'Base URL',
                controller: _baseUrl,
                hintText: _presetBaseUrl,
                keyboardType: TextInputType.url,
                onChanged: (_) => _markConfigChanged(),
              ),
              _rowDivider(t),
              _InlineEditRow(
                label: '模型名',
                controller: _model,
                hintText: 'qwen3-vl-plus',
                onChanged: (_) => _markConfigChanged(),
              ),
              _rowDivider(t),
              _InlineEditRow(
                label: 'API Key',
                controller: _apiKey,
                hintText: 'sk-...',
                masked: true,
                onChanged: (_) => _markConfigChanged(),
              ),
              _rowDivider(t),
              SettingsValueRow(
                label: '每日上限',
                value: '$_dailyLimit',
                showChevron: false,
                valueWidget: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _StepperButton(
                      icon: Icons.remove_rounded,
                      label: '减少每日上限',
                      onTap: _dailyLimit > 1 ? () => _stepDailyLimit(-1) : null,
                    ),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: t.space.sm),
                      child: Text(
                        '$_dailyLimit',
                        style: t.text.body.copyWith(color: t.textPrimary),
                      ),
                    ),
                    _StepperButton(
                      icon: Icons.add_rounded,
                      label: '增加每日上限',
                      onTap: _dailyLimit < 200
                          ? () => _stepDailyLimit(1)
                          : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.md),
        const InlineNotice(
          message: '仅保存在本机，不会写入备份',
          icon: Icons.lock_outline_rounded,
        ),
      ],
    );
  }
}

Widget _rowDivider(AppTokens t) => Container(
  height: t.space.hairline,
  margin: EdgeInsets.symmetric(horizontal: t.space.lg),
  color: t.divider,
);

/// Label/value row that turns into an inline text field on tap. The field
/// edits the page controller directly, so the parent always holds the latest
/// value; focus loss or the trailing check ends the edit.
class _InlineEditRow extends StatefulWidget {
  const _InlineEditRow({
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
  State<_InlineEditRow> createState() => _InlineEditRowState();
}

class _InlineEditRowState extends State<_InlineEditRow> {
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
    // Defer so moving focus to another row does not fight that row's rebuild.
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
                label: _revealed ? '隐藏 API Key' : '显示 API Key',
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
                label: _revealed ? '隐藏 API Key' : '显示 API Key',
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

class _StepperButton extends StatelessWidget {
  const _StepperButton({required this.icon, required this.label, this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: PressableScale(
        onTap: onTap,
        child: SizedBox(
          width: AppSpacing.s40,
          height: AppSpacing.s40,
          child: Center(
            child: Container(
              width: AppSpacing.s32,
              height: AppSpacing.s32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: t.cardMuted,
                borderRadius: BorderRadius.circular(t.radii.iconTile),
              ),
              child: Icon(
                icon,
                size: AppSpacing.s18,
                color: enabled ? t.textPrimary : t.textTertiary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
