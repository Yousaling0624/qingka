import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/services/ai_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/widgets/common.dart';

class AiSettingsScreen extends ConsumerStatefulWidget {
  const AiSettingsScreen({super.key});

  @override
  ConsumerState<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends ConsumerState<AiSettingsScreen> {
  final _baseUrl = TextEditingController();
  final _model = TextEditingController();
  final _apiKey = TextEditingController();
  final _dailyLimit = TextEditingController();
  bool _loaded = false;
  bool _enabled = true;
  bool _obscure = true;
  bool _saving = false;
  bool _testing = false;

  @override
  void dispose() {
    _baseUrl.dispose();
    _model.dispose();
    _apiKey.dispose();
    _dailyLimit.dispose();
    super.dispose();
  }

  void _load(AiConfig config) {
    if (_loaded) return;
    _baseUrl.text = config.baseUrl;
    _model.text = config.model;
    _apiKey.text = config.apiKey;
    _dailyLimit.text = config.dailyLimit.toString();
    _enabled = config.enabled;
    _loaded = true;
  }

  AiConfig _currentConfig() => AiConfig(
    baseUrl: _baseUrl.text.trim(),
    model: _model.text.trim(),
    apiKey: _apiKey.text.trim(),
    enabled: _enabled,
    dailyLimit:
        int.tryParse(_dailyLimit.text.trim()) ?? AiConfig.defaults.dailyLimit,
  );

  bool _isHttpsUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme.toLowerCase() == 'https' &&
        uri.host.isNotEmpty;
  }

  Future<void> _test() async {
    if (_testing) return;
    final config = _currentConfig();
    if (config.baseUrl.isNotEmpty && !_isHttpsUrl(config.baseUrl)) {
      showAppSnack(context, 'Base URL 必须使用 https://', error: true);
      return;
    }
    setState(() => _testing = true);
    try {
      await ref.read(aiServiceProvider).testConnection(_currentConfig());
      if (!mounted) return;
      showAppSnack(context, '连接成功，配置可用');
    } on AiException catch (e) {
      if (!mounted) return;
      showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (!mounted) return;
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

  void _applyPreset(String baseUrl, String model) {
    setState(() {
      _baseUrl.text = baseUrl;
      _model.text = model;
    });
  }

  @override
  Widget build(BuildContext context) {
    final configAsync = ref.watch(aiConfigProvider);
    if (configAsync.hasValue) {
      _load(configAsync.value!);
    }
    if (configAsync.isLoading && !_loaded) {
      return const AppBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(child: CircularProgressIndicator(color: AppColors.mint)),
        ),
      );
    }
    if (configAsync.hasError && !_loaded) {
      return AppBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.s24),
              child: GlassCard(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      '读取 AI 配置失败',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppSpacing.s8),
                    Text(
                      '${configAsync.error}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: AppFontSizes.s11,
                        color: AppColors.muted,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    FilledButton(
                      onPressed: () => ref.invalidate(aiConfigProvider),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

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
                        'AI 识别',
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
                            Icons.auto_awesome_rounded,
                            size: 21,
                            color: AppColors.mint,
                          ),
                          const SizedBox(width: AppSpacing.s12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '启用拍照识别',
                                  style: TextStyle(
                                    fontSize: AppFontSizes.s14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                SizedBox(height: AppSpacing.s2),
                                Text(
                                  '没有 API Key 时会返回演示结果',
                                  style: TextStyle(
                                    fontSize: AppFontSizes.s10_5,
                                    color: AppColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch.adaptive(
                            value: _enabled,
                            activeThumbColor: AppColors.mint,
                            onChanged: (value) =>
                                setState(() => _enabled = value),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    const Text(
                      '预设',
                      style: TextStyle(
                        fontSize: AppFontSizes.s13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s8),
                    Wrap(
                      spacing: AppSpacing.s8,
                      runSpacing: 8,
                      children: [
                        GlassPill(
                          label: 'Qwen3-VL-Plus',
                          selected: _model.text == 'qwen3-vl-plus',
                          onTap: () => _applyPreset(
                            'https://dashscope.aliyuncs.com/compatible-mode/v1',
                            'qwen3-vl-plus',
                          ),
                        ),
                        GlassPill(
                          label: 'Qwen3-VL-Flash',
                          selected: _model.text == 'qwen3-vl-flash',
                          onTap: () => _applyPreset(
                            'https://dashscope.aliyuncs.com/compatible-mode/v1',
                            'qwen3-vl-flash',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    GlassCard(
                      radius: AppRadii.r24,
                      padding: const EdgeInsets.all(AppSpacing.s16),
                      child: Column(
                        children: [
                          TextField(
                            controller: _baseUrl,
                            keyboardType: TextInputType.url,
                            decoration: const InputDecoration(
                              labelText: 'Base URL',
                              hintText: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s12),
                          TextField(
                            controller: _model,
                            decoration: const InputDecoration(
                              labelText: '模型名',
                              hintText: 'qwen3-vl-plus',
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s12),
                          TextField(
                            controller: _apiKey,
                            obscureText: _obscure,
                            autocorrect: false,
                            enableSuggestions: false,
                            decoration: InputDecoration(
                              labelText: 'API Key',
                              hintText: 'sk-...',
                              suffixIcon: IconButton(
                                onPressed: () =>
                                    setState(() => _obscure = !_obscure),
                                icon: Icon(
                                  _obscure
                                      ? Icons.visibility_off_rounded
                                      : Icons.visibility_rounded,
                                  size: 19,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s12),
                          TextField(
                            controller: _dailyLimit,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: '每日识别次数上限',
                              suffixText: '次',
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    const GlassCard(
                      radius: AppRadii.r20,
                      padding: EdgeInsets.all(AppSpacing.s15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 16,
                                color: AppColors.mint,
                              ),
                              SizedBox(width: AppSpacing.s8),
                              Text(
                                'Key 存在系统安全存储，不写入备份文件',
                                style: TextStyle(
                                  fontSize: AppFontSizes.s10_5,
                                  color: AppColors.muted,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: AppSpacing.s8),
                          Text(
                            '支持任意 OpenAI 兼容的视觉模型接口（DashScope、豆包、OpenAI、Gemini 兼容网关等）。Qwen3-VL-Plus 官方价约 ¥4/千张图片，以实际账单为准；每日次数限制可防止误用。',
                            style: TextStyle(
                              fontSize: AppFontSizes.s10_5,
                              color: AppColors.muted,
                              height: 1.55,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s18),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _testing ? null : _test,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 46),
                            ),
                            icon: _testing
                                ? const SizedBox(
                                    width: 17,
                                    height: 17,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(
                                    Icons.wifi_tethering_rounded,
                                    size: 18,
                                  ),
                            label: const Text('测试配置'),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.s10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _saving ? null : _save,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 46),
                            ),
                            icon: _saving
                                ? const SizedBox(
                                    width: 17,
                                    height: 17,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.check_rounded, size: 18),
                            label: const Text('保存'),
                          ),
                        ),
                      ],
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
