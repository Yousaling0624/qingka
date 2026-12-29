import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/local_model.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/repositories/ai_settings_repository.dart';
import '../../core/services/ai_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

enum _TestStatus { idle, testing, success, failure }

bool _isSupportedUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null || uri.host.isEmpty) return false;
  final scheme = uri.scheme.toLowerCase();
  return scheme == 'http' || scheme == 'https';
}

class AiSettingsScreen extends ConsumerStatefulWidget {
  const AiSettingsScreen({super.key});

  @override
  ConsumerState<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends ConsumerState<AiSettingsScreen> {
  final _baseUrl = TextEditingController();
  final _model = TextEditingController();
  final _apiKey = TextEditingController();
  bool _loaded = false;
  bool _enabled = true;
  AiEngine _engine = AiEngine.cloud;
  bool? _strictFoodLibraryMatch;
  bool _cloudEnableSearch = false;
  AiPreset _preset = AiPreset.custom;
  bool _saving = false;
  bool _switchingEngine = false;
  bool _testing = false;
  int _testEpoch = 0;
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
    _enabled = config.enabled;
    _engine = config.engine;
    _strictFoodLibraryMatch = config.strictFoodLibraryMatch;
    _cloudEnableSearch = config.cloudEnableSearch;
    _preset = aiPresetForBaseUrl(config.baseUrl);
    _loaded = true;
  }

  AiConfig _currentConfig() => AiConfig(
    baseUrl: _baseUrl.text.trim(),
    model: _model.text.trim(),
    apiKey: _apiKey.text.trim(),
    enabled: _enabled,
    engine: _engine,
    strictFoodLibraryMatch: _strictFoodLibraryMatch,
    cloudEnableSearch: _cloudEnableSearch,
  );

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

  bool _isDashScopeUrl(String value) =>
      (Uri.tryParse(value.trim())?.host.toLowerCase() ?? '').contains(
        'dashscope.aliyuncs.com',
      );

  Future<void> _toggleStrictLibraryMatch(bool value) async {
    final db = ref.read(databaseProvider);
    setState(() => _strictFoodLibraryMatch = value);
    await db.setSetting(SettingsKeys.strictFoodLibraryMatch, value.toString());
    ref.invalidate(aiConfigProvider);
  }

  void _resetTestState() {
    _testEpoch++;
    _testing = false;
    _testStatus = _TestStatus.idle;
    _testError = '';
  }

  void _markConfigChanged() {
    setState(_resetTestState);
  }

  void _handleBaseUrlChanged(String value) {
    setState(() {
      _preset = aiPresetForBaseUrl(value);
      _resetTestState();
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
    if (_testing || _engine != AiEngine.cloud) return;
    final baseUrl = normalizeAiBaseUrl(_baseUrl.text);
    final model = _model.text.trim();
    if (baseUrl.isEmpty || model.isEmpty) {
      _failTest('请填写 Base URL 和模型名');
      return;
    }
    if (!_isSupportedUrl(baseUrl)) {
      _failTest('Base URL 需以 http:// 或 https:// 开头');
      return;
    }
    if (_apiKey.text.trim().isEmpty) {
      _failTest('请先填写 API Key');
      return;
    }

    final epoch = _testEpoch;
    setState(() {
      _testing = true;
      _testStatus = _TestStatus.testing;
      _testError = '';
    });
    try {
      await ref
          .read(aiServiceProvider)
          .testConnection(_currentConfig().copyWith(baseUrl: baseUrl));
      if (!mounted || epoch != _testEpoch) return;
      setState(() => _testStatus = _TestStatus.success);
      showAppSnack(context, '连接成功，配置可用');
    } on AiException catch (e) {
      if (!mounted || epoch != _testEpoch) return;
      setState(() {
        _testStatus = _TestStatus.failure;
        _testError = e.message;
      });
      showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (!mounted || epoch != _testEpoch) return;
      setState(() {
        _testStatus = _TestStatus.failure;
        _testError = '$e';
      });
      showAppSnack(context, '连接失败：$e', error: true);
    } finally {
      if (mounted && epoch == _testEpoch) {
        setState(() => _testing = false);
      }
    }
  }

  Future<void> _setEngine(AiEngine engine) async {
    if (_engine == engine || _saving || _switchingEngine) return;
    final previous = _engine;
    setState(() {
      _engine = engine;
      _switchingEngine = true;
      _resetTestState();
    });
    try {
      await ref.read(aiSettingsRepositoryProvider).saveEngine(engine);
      ref.invalidate(aiConfigProvider);
      ref.invalidate(settingsProvider);
      ref.invalidate(dailyCopyProvider);
      ref.invalidate(recommendationsProvider);
      if (!mounted) return;
    } catch (e) {
      if (!mounted) return;
      setState(() => _engine = previous);
      showAppSnack(context, '切换识别方式失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _switchingEngine = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final baseUrl = normalizeAiBaseUrl(_baseUrl.text);
    final config = _currentConfig().copyWith(baseUrl: baseUrl);
    if (_engine == AiEngine.cloud &&
        config.enabled &&
        (baseUrl.isEmpty || config.model.isEmpty)) {
      showAppSnack(context, '请填写 Base URL 和模型名', error: true);
      return;
    }
    if (baseUrl.isNotEmpty && !_isSupportedUrl(baseUrl)) {
      showAppSnack(context, 'Base URL 需以 http:// 或 https:// 开头', error: true);
      return;
    }

    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(aiSettingsRepositoryProvider).saveConfig(config);
      ref.invalidate(aiConfigProvider);
      ref.invalidate(dailyCopyProvider);
      ref.invalidate(recommendationsProvider);
      ref.invalidate(settingsProvider);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('AI 配置已保存')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '保存失败：$e', error: true);
    }
  }

  void _applyPreset(AiPreset preset) {
    setState(() {
      _preset = preset;
      if (preset != AiPreset.custom) {
        _baseUrl.text = preset.baseUrl!;
      }
      _resetTestState();
    });
  }

  Future<void> _openModelSheet() async {
    final service = ref.read(aiServiceProvider);
    final picked = await showAppSheet<String>(
      context,
      _ModelPickerSheet(
        initialModel: _model.text.trim(),
        baseUrl: _baseUrl.text.trim(),
        apiKey: _apiKey.text.trim(),
        onFetch: () {
          final config = _currentConfig();
          return service.fetchModels(
            config.copyWith(baseUrl: normalizeAiBaseUrl(config.baseUrl)),
          );
        },
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _model.text = picked;
      _testStatus = _TestStatus.idle;
      _testError = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final configAsync = ref.watch(aiConfigProvider);
    final local = ref.watch(localModelProvider);
    if (configAsync.hasValue) {
      _load(configAsync.value!);
    }
    if (configAsync.isLoading && !_loaded) {
      return AppDetailScaffold(
        title: 'AI 功能',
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
        title: 'AI 功能',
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
      title: 'AI 功能',
      onBack: () => context.pop(),
      bottomBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_engine == AiEngine.cloud) ...[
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
          ],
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
              title: '启用 AI 功能',
              subtitle: '用于拍照识别、一句话记录、推荐和每日文案',
              trailing: FeatureSwitch(
                value: _enabled,
                color: t.featureAi,
                onChanged: (value) => setState(() {
                  _enabled = value;
                  _resetTestState();
                }),
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.lg),
        const AppSectionTitle(
          title: '识别方式',
          subtitle: '拍照、一句话记录、菜名估算与营养表 OCR 使用的引擎',
        ),
        AppSegmentedControl<AiEngine>(
          values: AiEngine.values,
          selected: _engine,
          labelOf: (engine) => engine.label,
          onChanged: _setEngine,
        ),
        SizedBox(height: t.space.sm),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.fact_check_outlined,
              iconColor: t.featureAi,
              title: '严格匹配本地食物库',
              subtitle: _strictFoodLibraryMatch == null
                  ? (_engine == AiEngine.local
                        ? '跟随默认（本地模型已开启）：高置信命中才入库，其余确认后再记'
                        : '跟随默认（当前关闭）：AI 新菜自动加入食物库')
                  : (_strictFoodLibraryMatch!
                        ? '已开启：未命中不自动新建食物，需从食物库候选或联网确认'
                        : '已关闭：允许 AI 估算自动加入食物库'),
              trailing: FeatureSwitch(
                value: _strictFoodLibraryMatch ?? _engine == AiEngine.local,
                color: t.featureAi,
                onChanged: _toggleStrictLibraryMatch,
              ),
            ),
            if (_engine == AiEngine.cloud &&
                _isDashScopeUrl(_baseUrl.text)) ...[
              Divider(height: 1, indent: 52, color: t.divider),
              SettingsTile(
                icon: Icons.public_rounded,
                iconColor: t.featureAi,
                title: '云端联网搜索（服务商扩展）',
                subtitle: '仅向 DashScope 兼容接口发送 enable_search 参数，不影响其他服务商',
                trailing: FeatureSwitch(
                  value: _cloudEnableSearch,
                  color: t.featureAi,
                  onChanged: (value) => setState(() {
                    _cloudEnableSearch = value;
                  }),
                ),
              ),
            ],
          ],
        ),
        SizedBox(height: t.space.sm),
        InlineNotice(
          message: _engineNotice(local),
          icon: _engine == AiEngine.local
              ? Icons.offline_bolt_rounded
              : Icons.cloud_queue_rounded,
        ),
        SizedBox(height: t.space.lg),
        const AppSectionTitle(title: '服务商', subtitle: '兼容 OpenAI 协议的对话模型'),
        AppSegmentedControl<AiPreset>(
          values: AiPreset.values,
          selected: _preset,
          labelOf: (preset) => preset.label,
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
                hintText: 'https://api.deepseek.com/v1',
                keyboardType: TextInputType.url,
                onChanged: _handleBaseUrlChanged,
              ),
              _rowDivider(t),
              SettingsValueRow(
                label: '模型',
                value: _model.text.trim().isEmpty ? '未选择' : _model.text.trim(),
                onTap: _openModelSheet,
              ),
              _rowDivider(t),
              _InlineEditRow(
                label: 'API Key',
                controller: _apiKey,
                hintText: 'sk-...',
                masked: true,
                onChanged: (_) => _markConfigChanged(),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.md),
        const InlineNotice(
          message: 'API Key 仅保存在本机安全存储，不会写入备份。',
          icon: Icons.lock_outline_rounded,
        ),
        if (_baseUrl.text.trim().toLowerCase().startsWith('http://')) ...[
          SizedBox(height: t.space.sm),
          const InlineNotice(
            message: '当前使用 http，API Key 会以明文传输；建议仅用于本机或可信局域网。',
            icon: Icons.warning_amber_rounded,
          ),
        ],
        SizedBox(height: t.space.xl),
        const AppSectionTitle(
          title: '本地离线识别',
          subtitle: '本地模型离线识别；极速档与中餐定制档仅支持文字，云端失败时按档位能力回退',
        ),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.offline_bolt_rounded,
              iconColor: t.featureAi,
              title: '本地模型',
              subtitle: _localSubtitle(local),
              onTap: () => context.push('/settings/ai/local'),
            ),
          ],
        ),
      ],
    );
  }

  String _engineNotice(LocalModelState local) {
    if (!_enabled) {
      return 'AI 功能已关闭，当前不会使用云端 API 或本地模型；开启「启用 AI 功能」后生效。';
    }
    if (_engine == AiEngine.local) {
      if (!local.supported) {
        return '已选择本地模型，但当前设备不支持本地模型推理；请到「本地模型」查看原因或切回云端 API。';
      }
      if (!local.isReady) {
        return '已选择本地模型，但模型尚未就绪；请在下方「本地模型」下载或切换档位。';
      }
      final tier = local.selectedTier;
      return tier.supportsVision
          ? '当前固定使用 ${tier.label} 离线识别，不会发送云端请求。'
          : '当前固定使用 ${tier.label} 离线识别，不会发送云端请求；${tier.textOnlyScopeLabel}不支持拍照或营养表 OCR。';
    }
    if (!local.supported) {
      return '优先使用云端 API；当前设备不支持本地模型推理，云端不可用时无法回退。';
    }
    if (local.isReady) {
      final tier = local.selectedTier;
      return tier.supportsVision
          ? '优先使用云端 API；未配置 Key 或请求失败时自动切换到 ${tier.label}。'
          : '优先使用云端 API；未配置 Key 或请求失败时自动切换到 ${tier.label}（${tier.textOnlyScopeLabel}，拍照与营养表 OCR 不支持回退）。';
    }
    return '优先使用云端 API；下载本地模型后，未配置 Key 或请求失败时可自动回退。';
  }

  String _localSubtitle(LocalModelState local) {
    if (!local.supported) {
      return local.unsupportedReason ?? '当前设备不支持本地模型';
    }
    if (local.isDownloading) {
      final tier = local.downloadingTier!;
      return '正在下载 ${tier.label} ${(local.downloadFraction * 100).floor()}%';
    }
    if (local.isReady) {
      final tier = local.selectedTier;
      if (_engine == AiEngine.local) {
        return tier.supportsVision
            ? '${tier.label} 已就绪 · 当前使用本地模型识别'
            : '${tier.label} 已就绪 · 当前仅文字离线识别';
      }
      return tier.supportsVision
          ? '${tier.label} 已就绪 · 云端不可用时自动回退'
          : '${tier.label} 已就绪 · 仅文字可自动回退';
    }
    if (local.installedTiers.isNotEmpty) {
      final tier = local.installedTiers.first;
      return tier.supportsVision
          ? '${tier.label} 已下载 · 设为当前后可用于离线识别'
          : '${tier.label} 已下载 · 设为当前后可用于文字离线识别';
    }
    return '下载本地模型（主力档、极速档或中餐定制档），离线也能识别';
  }
}

Widget _rowDivider(AppTokens t) => Container(
  height: t.space.hairline,
  margin: EdgeInsets.symmetric(horizontal: t.space.lg),
  color: t.divider,
);

/// Searchable model picker. The list comes from `/models`; a manual field is
/// kept as the fallback for gateways that do not implement the endpoint.
class _ModelPickerSheet extends StatefulWidget {
  const _ModelPickerSheet({
    required this.initialModel,
    required this.baseUrl,
    required this.apiKey,
    required this.onFetch,
  });

  final String initialModel;
  final String baseUrl;
  final String apiKey;
  final Future<List<String>> Function() onFetch;

  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  final _search = TextEditingController();
  late final _manual = TextEditingController(text: widget.initialModel);
  List<String> _models = const [];
  bool _loading = false;
  bool _fetched = false;
  String? _error;

  @override
  void dispose() {
    _search.dispose();
    _manual.dispose();
    super.dispose();
  }

  bool get _canFetch =>
      _isSupportedUrl(widget.baseUrl) && widget.apiKey.trim().isNotEmpty;

  List<String> get _visibleModels {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return _models;
    return _models
        .where((model) => model.toLowerCase().contains(query))
        .toList(growable: false);
  }

  Future<void> _fetch() async {
    if (_loading || !_canFetch) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final models = AiService.filterChatModels(await widget.onFetch());
      if (!mounted) return;
      setState(() {
        _models = models;
        _fetched = true;
        _loading = false;
      });
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        _models = const [];
        _fetched = true;
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _models = const [];
        _fetched = true;
        _loading = false;
        _error = '拉取模型失败：$e';
      });
    }
  }

  void _select(String model) => Navigator.of(context).pop(model);

  void _useManual() {
    final value = _manual.text.trim();
    if (value.isEmpty) return;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final visible = _visibleModels;
    final hasModels = _models.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('选择模型', style: t.text.section),
        SizedBox(height: t.space.xxs),
        Text('从服务商的 /models 接口拉取，或手动填写模型名。', style: t.text.caption),
        SizedBox(height: t.space.md),
        TextField(
          controller: _search,
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: '搜索模型',
            prefixIcon: const Icon(Icons.search_rounded, size: AppSpacing.s20),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    onPressed: () {
                      _search.clear();
                      setState(() {});
                    },
                    icon: const Icon(Icons.close_rounded, size: AppSpacing.s18),
                  ),
          ),
        ),
        SizedBox(height: t.space.sm),
        PillButton(
          label: _fetched ? '重新拉取' : '拉取模型',
          icon: Icons.cloud_download_outlined,
          style: PillButtonStyle.secondary,
          expand: true,
          loading: _loading,
          onPressed: _loading || !_canFetch ? null : _fetch,
        ),
        if (!_canFetch) ...[
          SizedBox(height: t.space.sm),
          const InlineNotice(
            message: '请先填写 https Base URL 和 API Key，再拉取模型。',
            icon: Icons.info_outline_rounded,
          ),
        ],
        if (_error != null) ...[
          SizedBox(height: t.space.sm),
          InlineNotice(
            message: _error!,
            icon: Icons.error_outline_rounded,
            color: t.warningStrong,
          ),
        ],
        if (_loading)
          Padding(
            padding: EdgeInsets.symmetric(vertical: t.space.lg),
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: t.accentStrong,
              ),
            ),
          )
        else if (_fetched && _error == null && !hasModels) ...[
          SizedBox(height: t.space.sm),
          const InlineNotice(
            message: '没有可用的对话模型，可尝试重新拉取或手动输入。',
            icon: Icons.info_outline_rounded,
          ),
        ] else if (_fetched && _error == null && visible.isEmpty) ...[
          SizedBox(height: t.space.sm),
          const InlineNotice(
            message: '没有匹配的模型，换个关键词试试。',
            icon: Icons.search_off_rounded,
          ),
        ],
        if (visible.isNotEmpty) ...[
          SizedBox(height: t.space.sm),
          for (final model in visible)
            Padding(
              padding: EdgeInsets.only(bottom: t.space.sm),
              child: NestedTile(
                title: model,
                trailing: model == widget.initialModel
                    ? Icon(
                        Icons.check_rounded,
                        size: AppSpacing.s18,
                        color: t.accentStrong,
                      )
                    : null,
                onTap: () => _select(model),
              ),
            ),
        ],
        SizedBox(height: t.space.lg),
        Text('手动输入', style: t.text.bodyStrong),
        SizedBox(height: t.space.sm),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _manual,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _useManual(),
                decoration: const InputDecoration(hintText: '手动输入模型名'),
              ),
            ),
            SizedBox(width: t.space.sm),
            PillButton(
              label: '确认',
              style: PillButtonStyle.primary,
              onPressed: _manual.text.trim().isEmpty ? null : _useManual,
            ),
          ],
        ),
      ],
    );
  }
}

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
