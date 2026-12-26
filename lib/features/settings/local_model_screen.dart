import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/local_model.dart';
import '../../core/providers.dart';
import '../../core/services/local_model_runtime.dart';
import '../../core/services/local_model_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

String formatModelBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  final mb = bytes / (1024 * 1024);
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
  return '${mb.round()} MB';
}

String _downloadBusyMessage(LocalModelState state, String action) =>
    state.isDownloadingLora
    ? 'LoRA 下载中，请等待完成或取消后再$action'
    : '模型下载中，请等待完成或取消后再$action';

const List<LocalModelTier> _extraTiers = [
  LocalModelTier.vision,
  LocalModelTier.lite,
  LocalModelTier.custom,
];

class LocalModelScreen extends ConsumerStatefulWidget {
  const LocalModelScreen({super.key});

  @override
  ConsumerState<LocalModelScreen> createState() => _LocalModelScreenState();
}

class _LocalModelScreenState extends ConsumerState<LocalModelScreen> {
  bool _busy = false;
  double? _loraScaleDraft;
  bool _moreModelsExpanded = false;
  bool _moreModelsTouched = false;
  bool _advancedExpanded = false;
  bool _loraExpanded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(localModelProvider.notifier).initialize();
    });
  }

  Future<void> _run(
    Future<void> Function() action,
    String failurePrefix,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on LocalModelException catch (error) {
      if (!mounted) return;
      showAppSnack(context, error.message, error: true);
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, '$failurePrefix：$error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download(LocalModelTier tier) async {
    final ok = await confirmAction(
      context,
      title: '下载${tier.label}？',
      message:
          '${tier.tagline}。\n\n'
          '模型${tier.sizeLabel}，${tier.memoryHint}。文件只保存在本机，'
          '建议连接 Wi-Fi 下载，之后可随时删除。',
      confirmLabel: '开始下载',
    );
    if (!ok || !mounted) return;
    await _run(
      () => ref.read(localModelProvider.notifier).download(tier),
      '下载失败',
    );
  }

  Future<void> _downloadLoraPreset(LocalLoraPreset preset) async {
    final state = ref.read(localModelProvider);
    final replacing = state.hasLora && !state.isLoraPresetInstalled(preset);
    final ok = await confirmAction(
      context,
      title: '下载「${preset.displayName}」？',
      message:
          '将下载 ${formatModelBytes(preset.sizeBytes)} 的中餐文字增强文件到本机并启用；'
          '${replacing ? '会替换当前的 LoRA 适配器；' : ''}'
          '文件只保存在本机，不写入备份或同步。',
      confirmLabel: '开始下载',
    );
    if (!ok || !mounted) return;
    await _run(
      () => ref.read(localModelProvider.notifier).downloadLoraPreset(preset),
      '下载 LoRA 失败',
    );
  }

  Future<void> _select(LocalModelTier tier) async {
    await _run(
      () => ref.read(localModelProvider.notifier).selectTier(tier),
      '切换失败',
    );
  }

  Future<void> _setSource(LocalModelDownloadSource source) async {
    if (_busy) {
      final state = ref.read(localModelProvider);
      if (state.isDownloading) {
        showAppSnack(
          context,
          _downloadBusyMessage(state, '切换下载源'),
          error: true,
        );
      }
      return;
    }
    await _run(
      () => ref.read(localModelProvider.notifier).setDownloadSource(source),
      '切换下载源失败',
    );
  }

  Future<void> _setAccelerator(LocalModelAccelerator accelerator) async {
    if (_busy) {
      final state = ref.read(localModelProvider);
      final message = state.isDownloading
          ? _downloadBusyMessage(state, '切换加速方式')
          : '请等待当前操作完成后再切换加速方式';
      showAppSnack(context, message, error: true);
      return;
    }
    await _run(
      () => ref.read(localModelProvider.notifier).setAccelerator(accelerator),
      '切换加速方式失败',
    );
  }

  Future<void> _setPerformanceMode(LocalModelPerformanceMode mode) async {
    if (_busy) {
      final state = ref.read(localModelProvider);
      final message = state.isDownloading
          ? _downloadBusyMessage(state, '切换性能模式')
          : '请等待当前操作完成后再切换性能模式';
      showAppSnack(context, message, error: true);
      return;
    }
    await _run(
      () => ref.read(localModelProvider.notifier).setPerformanceMode(mode),
      '切换性能模式失败',
    );
  }

  Future<void> _importNpu() async {
    if (_busy) return;
    final trusted = await confirmAction(
      context,
      title: '导入第三方 NPU 运行库？',
      message:
          '该 .so 是会在应用进程中执行的原生代码。应用会校验 arm64 ELF 格式，'
          '但无法验证文件来源和内容安全性；请只选择手机厂商提供的可信文件。',
      confirmLabel: '继续选择',
      destructive: true,
    );
    if (!trusted || !mounted) return;
    PlatformFile? picked;
    try {
      picked = await FilePicker.pickFile(
        dialogTitle: '选择厂商 NPU 运行库',
        type: FileType.custom,
        allowedExtensions: ['so'],
      );
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, '无法打开文件选择器：$error', error: true);
      return;
    }
    if (picked == null || !mounted) return;
    final file = picked;
    int? sizeBytes;
    try {
      sizeBytes = file.lengthSync() ?? await file.length();
    } catch (_) {
      sizeBytes = null;
    }
    if (!mounted) return;
    await _run(
      () => ref
          .read(localModelProvider.notifier)
          .importNpuLibrary(
            LocalNpuLibraryImport(
              name: file.name,
              sizeBytes: sizeBytes,
              openRead: file.readAsByteStream,
            ),
          ),
      '导入 NPU 运行库失败',
    );
  }

  Future<void> _removeNpu() async {
    final dispatch = ref.read(localModelProvider).npuDispatch;
    if (dispatch == null) return;
    final ok = await confirmAction(
      context,
      title: '移除 NPU 运行库？',
      message:
          '会从本机删除 ${dispatch.fileNames.join('、')}'
          '（${formatModelBytes(dispatch.sizeBytes)}）；之后可重新导入。',
      confirmLabel: '移除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(
      () => ref.read(localModelProvider.notifier).removeNpuLibrary(),
      '移除 NPU 运行库失败',
    );
  }

  Future<void> _delete(LocalModelTier tier) async {
    final ok = await confirmAction(
      context,
      title: '删除${tier.label}？',
      message:
          '会删除已下载的 ${tier.label} 模型文件（${tier.sizeLabel}）；'
          '之后可重新下载。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(
      () => ref.read(localModelProvider.notifier).deleteTier(tier),
      '删除失败',
    );
  }

  Future<void> _unload() async {
    await _run(() => ref.read(localModelProvider.notifier).unload(), '释放失败');
  }

  Future<void> _importLora() async {
    if (_busy) return;
    PlatformFile? picked;
    try {
      picked = await FilePicker.pickFile(
        dialogTitle: '选择 GGUF LoRA 适配器',
        type: FileType.custom,
        allowedExtensions: ['gguf'],
      );
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, '无法打开文件选择器：$error', error: true);
      return;
    }
    if (picked == null || !mounted) return;
    final file = picked;
    int? sizeBytes;
    try {
      sizeBytes = file.lengthSync() ?? await file.length();
    } catch (_) {
      sizeBytes = null;
    }
    if (!mounted) return;
    await _run(
      () => ref
          .read(localModelProvider.notifier)
          .importLora(
            LocalLoraImport(
              name: file.name,
              sizeBytes: sizeBytes,
              openRead: file.readAsByteStream,
            ),
          ),
      '导入 LoRA 失败',
    );
  }

  Future<void> _toggleLora(bool enabled) async {
    await _run(
      () => ref.read(localModelProvider.notifier).setLoraEnabled(enabled),
      '切换 LoRA 失败',
    );
  }

  Future<void> _setLoraScale(double value) async {
    await _run(
      () => ref.read(localModelProvider.notifier).setLoraScale(value),
      '保存 LoRA 强度失败',
    );
    if (mounted) setState(() => _loraScaleDraft = null);
  }

  Future<void> _removeLora() async {
    final adapter = ref.read(localModelProvider).loraAdapter;
    if (adapter == null) return;
    final ok = await confirmAction(
      context,
      title: '移除 LoRA 适配器？',
      message:
          '会从本机删除「${adapter.fileName}」'
          '（${formatModelBytes(adapter.sizeBytes)}）；之后可重新导入。',
      confirmLabel: '移除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(
      () => ref.read(localModelProvider.notifier).removeLora(),
      '移除 LoRA 失败',
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final state = ref.watch(localModelProvider);
    final moreModelsExpanded = _moreModelsTouched
        ? _moreModelsExpanded
        : state.selectedTier != LocalModelTier.standard ||
              (state.downloadingTier != null &&
                  state.downloadingTier != LocalModelTier.standard);

    return AppDetailScaffold(
      title: '本地模型',
      onBack: () => context.pop(),
      children: [
        _OverviewCard(state: state),
        if (!state.supported) ...[
          SizedBox(height: t.space.md),
          InlineNotice(
            message: state.unsupportedReason ?? '当前设备不支持本地模型推理',
            icon: Icons.warning_amber_rounded,
            color: t.warningStrong,
          ),
        ],
        if (state.downloadError != null) ...[
          SizedBox(height: t.space.md),
          InlineNotice(
            message: state.downloadError!,
            icon: Icons.error_outline_rounded,
            color: t.warningStrong,
          ),
        ],
        if (state.loadError != null) ...[
          SizedBox(height: t.space.md),
          InlineNotice(
            message: state.loadError!,
            icon: Icons.error_outline_rounded,
            color: t.warningStrong,
          ),
        ],
        SizedBox(height: t.space.xl),
        const AppSectionTitle(
          title: '选择模型',
          subtitle: '下载后自动设为当前；不确定选哪个，直接用推荐款即可',
        ),
        if (!state.initialized)
          Padding(
            padding: EdgeInsets.symmetric(vertical: t.space.xxl),
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: t.accentStrong,
              ),
            ),
          )
        else ...[
          _TierCard(
            tier: LocalModelTier.standard,
            state: state,
            busy: _busy,
            onDownload: () => _download(LocalModelTier.standard),
            onCancel: () =>
                ref.read(localModelProvider.notifier).cancelDownload(),
            onSelect: () => _select(LocalModelTier.standard),
            onDelete: () => _delete(LocalModelTier.standard),
            onUnload: _unload,
          ),
          SizedBox(height: t.space.md),
          SettingsGroup(
            children: [
              SettingsTile(
                icon: Icons.widgets_rounded,
                iconColor: t.featureAi,
                title: '更多模型',
                subtitle: moreModelsExpanded
                    ? '按需选择：更小体积或中餐优化'
                    : '内存小、主要拍中餐或只记文字时再选',
                trailing: Icon(
                  moreModelsExpanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 20,
                  color: t.textTertiary,
                ),
                onTap: () {
                  setState(() {
                    _moreModelsTouched = true;
                    _moreModelsExpanded = !moreModelsExpanded;
                  });
                },
              ),
            ],
          ),
          if (moreModelsExpanded) ...[
            SizedBox(height: t.space.md),
            for (final tier in _extraTiers) ...[
              _TierCard(
                tier: tier,
                state: state,
                busy: _busy,
                onDownload: () => _download(tier),
                onCancel: () =>
                    ref.read(localModelProvider.notifier).cancelDownload(),
                onSelect: () => _select(tier),
                onDelete: () => _delete(tier),
                onUnload: _unload,
              ),
              SizedBox(height: t.space.md),
            ],
          ],
        ],
        SizedBox(height: t.space.lg),
        const AppSectionTitle(title: '进阶设置', subtitle: '普通使用保持默认即可'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.tune_rounded,
              iconColor: t.featureAi,
              title: '高级设置',
              subtitle:
                  '${state.accelerator.label} · ${state.performanceMode.label} · '
                  '下载源：${state.downloadSource.label}',
              trailing: Icon(
                _advancedExpanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 20,
                color: t.textTertiary,
              ),
              onTap: () =>
                  setState(() => _advancedExpanded = !_advancedExpanded),
            ),
          ],
        ),
        if (_advancedExpanded) ...[
          SizedBox(height: t.space.md),
          _buildAdvancedSettings(context, state),
        ],
        SizedBox(height: t.space.md),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.auto_awesome_rounded,
              iconColor: t.featureAi,
              title: '模型微调（可选）',
              subtitle: _loraSummary(state),
              trailing: Icon(
                _loraExpanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 20,
                color: t.textTertiary,
              ),
              onTap: () => setState(() => _loraExpanded = !_loraExpanded),
            ),
          ],
        ),
        if (_loraExpanded) ...[
          SizedBox(height: t.space.md),
          for (final preset in LocalModelCatalog.loraPresets) ...[
            _LoraPresetCard(
              preset: preset,
              state: state,
              busy: _busy,
              onDownload: () => _downloadLoraPreset(preset),
              onCancel: () =>
                  ref.read(localModelProvider.notifier).cancelDownload(),
            ),
            SizedBox(height: t.space.md),
          ],
          _LoraCard(
            state: state,
            busy: _busy,
            scale: _loraScaleDraft ?? state.loraScale,
            onImport: _importLora,
            onToggle: _toggleLora,
            onScaleChanged: (value) => setState(() => _loraScaleDraft = value),
            onScaleChangeEnd: _setLoraScale,
            onRemove: _removeLora,
          ),
        ],
      ],
    );
  }

  Widget _buildAdvancedSettings(BuildContext context, LocalModelState state) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AppSectionTitle(
          title: '加速方式',
          subtitle: '优先用 GPU / NPU 加速，失败时自动改用 CPU',
        ),
        AppSegmentedControl<LocalModelAccelerator>(
          values: LocalModelAccelerator.values,
          selected: state.accelerator,
          labelOf: (accelerator) => accelerator.label,
          onChanged: _setAccelerator,
        ),
        SizedBox(height: t.space.xs),
        Text(state.accelerator.description, style: t.text.caption),
        if (state.loadedTier != null && state.loadedDevice != null) ...[
          SizedBox(height: t.space.xs),
          Text(
            '当前 ${state.loadedTier!.label} 运行在 ${state.loadedDevice!.label}'
            '${_fallbackSuffix(state)}',
            style: t.text.caption.copyWith(
              color: t.accentStrong,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        SizedBox(height: t.space.md),
        _NpuCard(
          state: state,
          busy: _busy,
          onImport: _importNpu,
          onRemove: _removeNpu,
        ),
        SizedBox(height: t.space.xl),
        const AppSectionTitle(title: '性能模式', subtitle: '均衡更流畅，性能优先识别更快'),
        AppSegmentedControl<LocalModelPerformanceMode>(
          values: LocalModelPerformanceMode.values,
          selected: state.performanceMode,
          labelOf: (mode) => mode.label,
          onChanged: _setPerformanceMode,
        ),
        SizedBox(height: t.space.xs),
        Text(state.performanceMode.description, style: t.text.caption),
        SizedBox(height: t.space.xl),
        const AppSectionTitle(title: '下载源', subtitle: '默认国内镜像，下载失败时自动尝试另一个源'),
        AppSegmentedControl<LocalModelDownloadSource>(
          values: LocalModelDownloadSource.values,
          selected: state.downloadSource,
          labelOf: (source) => source.label,
          onChanged: _setSource,
        ),
        SizedBox(height: t.space.xs),
        Text(
          '当前优先 ${state.downloadSource.host}；'
          '不可用时自动回退 ${state.downloadSource.fallbackHost}。',
          style: t.text.caption,
        ),
      ],
    );
  }
}

class _OverviewStatus {
  const _OverviewStatus({
    required this.icon,
    required this.title,
    this.detail,
    this.active = false,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final bool active;
}

_OverviewStatus _overviewStatus(LocalModelState state) {
  if (!state.initialized) {
    return const _OverviewStatus(
      icon: Icons.hourglass_top_rounded,
      title: '正在检查本地模型…',
    );
  }
  if (!state.supported) {
    return const _OverviewStatus(
      icon: Icons.info_outline_rounded,
      title: '当前设备不支持离线识别',
      detail: '可查看下方说明，或继续使用云端 API。',
    );
  }
  final downloadingTier = state.downloadingTier;
  if (downloadingTier != null) {
    return _OverviewStatus(
      icon: Icons.download_rounded,
      title: '正在下载：${downloadingTier.label}',
      detail: '已完成 ${(state.downloadFraction * 100).floor()}%，完成后会自动设为当前',
      active: true,
    );
  }
  if (state.isDownloadingLora) {
    return _OverviewStatus(
      icon: Icons.download_rounded,
      title: '正在下载模型微调',
      detail: '已完成 ${(state.loraDownloadFraction * 100).floor()}%',
      active: true,
    );
  }
  if (state.isReady) {
    final tier = state.selectedTier;
    final String detail;
    if (state.isLoadingTier(tier)) {
      detail = '正在准备模型…';
    } else if (state.isLoadedTier(tier)) {
      detail = '已就绪，${_runningDeviceText(state)}';
    } else if (tier.supportsVision) {
      detail = '已下载，首次识别时会自动载入';
    } else {
      detail = '已下载，仅支持文字识别，首次识别时会自动载入';
    }
    return _OverviewStatus(
      icon: Icons.check_circle_rounded,
      title: '当前使用：${tier.label}',
      detail: detail,
      active: true,
    );
  }
  if (state.installedTiers.isNotEmpty) {
    return _OverviewStatus(
      icon: Icons.download_done_rounded,
      title: '${state.selectedTier.label} 尚未下载',
      detail: '在下方下载它，或把已下载的模型设为当前。',
    );
  }
  return const _OverviewStatus(
    icon: Icons.offline_bolt_outlined,
    title: '还没有可用的模型',
    detail: '从下方选一个模型下载即可离线识别。',
  );
}

String _runningDeviceText(LocalModelState state) {
  final device = state.loadedDevice;
  if (device == null) return '可以开始识别';
  if (state.fellBackFromNpu) return 'NPU 不可用，已改用 ${device.label}';
  if (state.fellBackToCpu) return 'GPU 不可用，已改用 CPU';
  return switch (device) {
    LocalModelDevice.gpu => '正在用 GPU 加速',
    LocalModelDevice.npu => '正在用 NPU 加速',
    LocalModelDevice.cpu => '正在用 CPU 运行',
  };
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.state});

  final LocalModelState state;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final status = _overviewStatus(state);
    final statusColor = status.active ? t.accentStrong : t.textSecondary;
    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FeatureIcon(
                icon: Icons.offline_bolt_rounded,
                color: t.featureAi,
                size: 40,
                iconSize: 22,
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('离线也能识别', style: t.text.cardTitle),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      '模型在手机里运行，照片和文字不会上传。',
                      style: t.text.caption.copyWith(height: 1.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.md),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(t.space.md),
            decoration: BoxDecoration(
              color: t.cardMuted,
              borderRadius: BorderRadius.circular(t.radii.nested),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: t.space.xxxs),
                  child: Icon(status.icon, size: 18, color: statusColor),
                ),
                SizedBox(width: t.space.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(status.title, style: t.text.bodyStrong),
                      if (status.detail != null) ...[
                        SizedBox(height: t.space.xxxs),
                        Text(
                          status.detail!,
                          style: t.text.caption.copyWith(height: 1.45),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: t.space.md),
          Text(
            '在「AI 功能 → 识别方式」选择「本地模型」即可使用；云端失败时也会自动尝试。',
            style: t.text.caption.copyWith(height: 1.5),
          ),
          SizedBox(height: t.space.xs),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.lock_outline_rounded,
                  size: 14,
                  color: t.textTertiary,
                ),
              ),
              SizedBox(width: t.space.xs),
              Expanded(
                child: Text(
                  '模型只保存在手机里，不写入备份或同步。',
                  style: t.text.caption.copyWith(height: 1.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TierCard extends StatelessWidget {
  const _TierCard({
    required this.tier,
    required this.state,
    required this.busy,
    required this.onDownload,
    required this.onCancel,
    required this.onSelect,
    required this.onDelete,
    required this.onUnload,
  });

  final LocalModelTier tier;
  final LocalModelState state;
  final bool busy;
  final VoidCallback onDownload;
  final VoidCallback onCancel;
  final VoidCallback onSelect;
  final VoidCallback onDelete;
  final VoidCallback onUnload;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final installed = state.isInstalled(tier);
    final downloading = state.isDownloadingTier(tier);
    final loading = state.isLoadingTier(tier);
    final loaded = state.isLoadedTier(tier);
    final selected = state.selectedTier == tier;
    final disabledByOtherDownload = state.isDownloading && !downloading;

    String status;
    Color statusColor = t.textSecondary;
    if (downloading) {
      status = '下载中 ${(state.downloadFraction * 100).floor()}%';
      statusColor = t.accentStrong;
    } else if (loading) {
      status = '正在准备…';
      statusColor = t.accentStrong;
    } else if (installed && selected) {
      status = loaded ? '当前使用 · 已就绪' : '当前使用 · 已下载';
      statusColor = t.accentStrong;
    } else if (installed) {
      status = '已下载';
    } else {
      status = '未下载';
    }

    final buttons = <Widget>[];
    if (downloading) {
      buttons.add(
        PillButton(
          label: '取消下载',
          style: PillButtonStyle.secondary,
          onPressed: onCancel,
        ),
      );
    } else if (!installed) {
      buttons.add(
        PillButton(
          label: '下载并使用',
          icon: Icons.download_rounded,
          style: PillButtonStyle.primary,
          onPressed: busy || disabledByOtherDownload || !state.supported
              ? null
              : onDownload,
        ),
      );
    } else if (!selected) {
      buttons.add(
        PillButton(
          label: '设为当前',
          style: PillButtonStyle.primary,
          onPressed: busy || disabledByOtherDownload ? null : onSelect,
        ),
      );
    } else if (loaded) {
      buttons.add(
        PillButton(
          label: '释放内存',
          style: PillButtonStyle.secondary,
          onPressed: busy || loading ? null : onUnload,
        ),
      );
    }
    if (installed) {
      buttons.add(
        PillButton(
          label: '删除',
          style: PillButtonStyle.secondary,
          onPressed: busy || downloading || loading ? null : onDelete,
        ),
      );
    }

    return BentoCard(
      padding: EdgeInsets.all(t.space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: t.space.xs,
                  runSpacing: t.space.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(tier.label, style: t.text.cardTitle),
                    if (tier.recommended)
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: t.space.xs,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: t.accentSoft,
                          borderRadius: BorderRadius.circular(t.radii.pill),
                        ),
                        child: Text(
                          '推荐',
                          style: t.text.caption.copyWith(
                            color: t.accentStrong,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              Text(
                status,
                style: t.text.caption.copyWith(
                  color: statusColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.xs),
          Text(tier.tagline, style: t.text.body),
          SizedBox(height: t.space.sm),
          Wrap(
            spacing: t.space.xs,
            runSpacing: t.space.xxs,
            children: [
              _MetaChip(icon: Icons.sd_storage_rounded, label: tier.sizeLabel),
              _MetaChip(icon: Icons.memory_rounded, label: tier.memoryHint),
              _MetaChip(
                icon: tier.supportsVision
                    ? Icons.visibility_rounded
                    : Icons.text_fields_rounded,
                label: tier.supportsVision ? '支持拍照 / 营养表' : '仅文字',
              ),
              if (loaded && state.loadedDevice != null)
                _MetaChip(
                  icon: Icons.speed_rounded,
                  label: _deviceChipLabel(
                    state.loadedDevice!,
                    fellBack: state.fellBackToCpu,
                    fellBackFromNpu: state.fellBackFromNpu,
                  ),
                ),
              if (loaded && tier.supportsCustomLora && state.isLoraActive)
                _MetaChip(
                  icon: Icons.tune_rounded,
                  label: 'LoRA ×${state.loraScale.toStringAsFixed(1)}',
                ),
            ],
          ),
          if (downloading) ...[
            SizedBox(height: t.space.md),
            ProgressBar(value: state.downloadFraction, color: t.accentStrong),
            SizedBox(height: t.space.xs),
            Text(
              '${formatModelBytes(state.downloadReceivedBytes)} / '
              '${formatModelBytes(state.downloadTotalBytes)}',
              style: t.text.caption,
            ),
          ],
          if (buttons.isNotEmpty) ...[
            SizedBox(height: t.space.md),
            Wrap(
              spacing: t.space.sm,
              runSpacing: t.space.xs,
              children: buttons,
            ),
          ],
        ],
      ),
    );
  }
}

String _loraSummary(LocalModelState state) {
  final adapter = state.loraAdapter;
  if (adapter == null) return '让「2B 主力档」更懂中餐文字';
  if (!state.loraEnabled) return '已安装 ${adapter.fileName} · 已停用';
  final preset = LocalModelCatalog.loraPresetById(adapter.presetId);
  return '已启用：${preset?.displayName ?? adapter.fileName}';
}

class _LoraPresetCard extends StatelessWidget {
  const _LoraPresetCard({
    required this.preset,
    required this.state,
    required this.busy,
    required this.onDownload,
    required this.onCancel,
  });

  final LocalLoraPreset preset;
  final LocalModelState state;
  final bool busy;
  final VoidCallback onDownload;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final installed = state.isLoraPresetInstalled(preset);
    final downloading = state.isDownloadingLoraPreset(preset);
    final disabledByOtherDownload = state.isDownloading && !downloading;
    final enabled = installed && state.loraEnabled;

    final String status;
    Color statusColor = t.textSecondary;
    if (downloading) {
      status = '下载中 ${(state.loraDownloadFraction * 100).floor()}%';
      statusColor = t.accentStrong;
    } else if (enabled) {
      status = '已下载并启用';
      statusColor = t.accentStrong;
    } else if (installed) {
      status = '已下载 · 已停用';
    } else {
      status = '未下载';
    }

    final buttons = <Widget>[];
    if (downloading) {
      buttons.add(
        PillButton(
          label: '取消下载',
          style: PillButtonStyle.secondary,
          onPressed: onCancel,
        ),
      );
    } else if (!installed) {
      buttons.add(
        PillButton(
          label: '下载并启用',
          icon: Icons.download_rounded,
          style: PillButtonStyle.primary,
          onPressed: busy || disabledByOtherDownload || !state.supported
              ? null
              : onDownload,
        ),
      );
    }

    return BentoCard(
      padding: EdgeInsets.all(t.space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FeatureIcon(
                icon: Icons.auto_awesome_rounded,
                color: t.featureAi,
                size: 36,
                iconSize: 20,
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(preset.displayName, style: t.text.cardTitle),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      '${formatModelBytes(preset.sizeBytes)} · 仅用于 2B 主力档',
                      style: t.text.caption,
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              Text(
                status,
                style: t.text.caption.copyWith(
                  color: statusColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.xs),
          Text(preset.description, style: t.text.caption.copyWith(height: 1.5)),
          if (downloading) ...[
            SizedBox(height: t.space.md),
            ProgressBar(
              value: state.loraDownloadFraction,
              color: t.accentStrong,
            ),
            SizedBox(height: t.space.xs),
            Text(
              '${formatModelBytes(state.loraDownloadReceivedBytes)} / '
              '${formatModelBytes(state.loraDownloadTotalBytes)}',
              style: t.text.caption,
            ),
          ],
          if (buttons.isNotEmpty) ...[
            SizedBox(height: t.space.md),
            Wrap(
              spacing: t.space.sm,
              runSpacing: t.space.xs,
              children: buttons,
            ),
          ],
        ],
      ),
    );
  }
}

class _LoraCard extends StatelessWidget {
  const _LoraCard({
    required this.state,
    required this.busy,
    required this.scale,
    required this.onImport,
    required this.onToggle,
    required this.onScaleChanged,
    required this.onScaleChangeEnd,
    required this.onRemove,
  });

  final LocalModelState state;
  final bool busy;
  final double scale;
  final VoidCallback onImport;
  final ValueChanged<bool> onToggle;
  final ValueChanged<double> onScaleChanged;
  final ValueChanged<double> onScaleChangeEnd;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final adapter = state.loraAdapter;
    final disabled = busy || state.isDownloading || !state.supported;
    if (adapter == null) {
      return BentoCard(
        padding: EdgeInsets.all(t.space.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '已有其他 LoRA 文件？可导入 GGUF 格式适配器（.gguf），叠加在「2B 主力档」上；'
              '文件只保存在本机，不写入备份或同步。',
              style: t.text.caption.copyWith(height: 1.5),
            ),
            SizedBox(height: t.space.md),
            Align(
              alignment: Alignment.centerLeft,
              child: PillButton(
                label: '导入 LoRA 文件',
                icon: Icons.upload_file_rounded,
                style: PillButtonStyle.secondary,
                onPressed: disabled ? null : onImport,
              ),
            ),
          ],
        ),
      );
    }

    final loadedStandard =
        state.loadedTier == LocalModelTier.standard && state.isLoraActive;
    final String statusText;
    if (!state.loraEnabled) {
      statusText = '已停用，2B 主力档会按原始基座运行。';
    } else if (state.selectedTier != LocalModelTier.standard) {
      statusText =
          '当前档位「${state.selectedTier.label}」不会应用 LoRA；'
          '切换到 2B 主力档后生效。';
    } else if (loadedStandard) {
      statusText = '当前 2B 主力档已应用 LoRA（×${scale.toStringAsFixed(1)}）。';
    } else {
      statusText = '下次载入 2B 主力档时生效；调整强度会重新载入模型。';
    }

    final sliderValue = scale
        .clamp(LocalModelCatalog.loraMinScale, LocalModelCatalog.loraMaxScale)
        .toDouble();
    final divisions =
        ((LocalModelCatalog.loraMaxScale - LocalModelCatalog.loraMinScale) /
                LocalModelCatalog.loraScaleStep)
            .round();

    return BentoCard(
      padding: EdgeInsets.all(t.space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              FeatureIcon(
                icon: Icons.tune_rounded,
                color: t.featureAi,
                size: 36,
                iconSize: 20,
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      adapter.fileName,
                      style: t.text.cardTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      '${formatModelBytes(adapter.sizeBytes)} · 仅用于 2B 主力档',
                      style: t.text.caption,
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              FeatureSwitch(
                value: state.loraEnabled,
                color: t.featureAi,
                onChanged: disabled ? null : onToggle,
              ),
            ],
          ),
          SizedBox(height: t.space.sm),
          Row(
            children: [
              SizedBox(width: 40, child: Text('强度', style: t.text.caption)),
              Expanded(
                child: Slider(
                  value: sliderValue,
                  min: LocalModelCatalog.loraMinScale,
                  max: LocalModelCatalog.loraMaxScale,
                  divisions: divisions,
                  label: '×${scale.toStringAsFixed(1)}',
                  onChanged: disabled ? null : onScaleChanged,
                  onChangeEnd: disabled ? null : onScaleChangeEnd,
                ),
              ),
              SizedBox(
                width: 44,
                child: Text(
                  '×${scale.toStringAsFixed(1)}',
                  textAlign: TextAlign.right,
                  style: t.text.captionStrong.copyWith(color: t.textSecondary),
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.xxs),
          Text(
            statusText,
            style: t.text.caption.copyWith(
              height: 1.5,
              color: loadedStandard ? t.accentStrong : null,
              fontWeight: loadedStandard ? FontWeight.w600 : null,
            ),
          ),
          SizedBox(height: t.space.sm),
          Wrap(
            spacing: t.space.sm,
            runSpacing: t.space.xs,
            children: [
              PillButton(
                label: '更换文件',
                icon: Icons.swap_horiz_rounded,
                style: PillButtonStyle.secondary,
                onPressed: disabled ? null : onImport,
              ),
              PillButton(
                label: '移除',
                style: PillButtonStyle.secondary,
                onPressed: disabled ? null : onRemove,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _fallbackSuffix(LocalModelState state) {
  final device = state.loadedDevice;
  if (device == null) return '';
  if (state.fellBackFromNpu) {
    return '（NPU 不可用，已自动回退 ${device.label}）';
  }
  if (state.fellBackToCpu) return '（GPU 不可用，已自动回退 CPU）';
  return '';
}

String _deviceChipLabel(
  LocalModelDevice device, {
  required bool fellBack,
  required bool fellBackFromNpu,
}) {
  return switch (device) {
    LocalModelDevice.gpu => 'GPU 加速',
    LocalModelDevice.npu => 'NPU 加速',
    LocalModelDevice.cpu =>
      fellBackFromNpu
          ? 'CPU（NPU 已回退）'
          : fellBack
          ? 'CPU（GPU 已回退）'
          : 'CPU 推理',
  };
}

class _NpuCard extends StatelessWidget {
  const _NpuCard({
    required this.state,
    required this.busy,
    required this.onImport,
    required this.onRemove,
  });

  final LocalModelState state;
  final bool busy;
  final VoidCallback onImport;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final dispatch = state.npuDispatch;
    final disabled = busy || state.isDownloading || !state.supported;
    final vendor = state.npuVendor;
    final bool available;
    final String statusText;
    if (!state.initialized) {
      available = false;
      statusText = '正在检测 NPU 运行库…';
    } else if (state.npuAvailable) {
      available = true;
      statusText = dispatch == null
          ? '已检测到设备内置的${vendor == null ? '' : ' $vendor'} NPU 运行库，可直接选择「NPU 优先」。'
          : '已识别为 ${vendor ?? '设备'} NPU 运行库，可在「中餐定制 2B」使用 NPU 推理。';
    } else {
      available = false;
      final reason = state.npuProbeMessage ?? '未检测到可用的 NPU 运行库';
      statusText = dispatch == null ? '$reason。' : '已导入，但当前不可用：$reason。';
    }

    final subtitle = dispatch == null
        ? '未导入 · 仅「中餐定制 2B」支持 NPU'
        : '${dispatch.primaryFileName} · ${formatModelBytes(dispatch.sizeBytes)}'
              '${dispatch.fileNames.length > 1 ? ' 等 ${dispatch.fileNames.length} 个文件' : ''}';

    return BentoCard(
      padding: EdgeInsets.all(t.space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              FeatureIcon(
                icon: Icons.memory_rounded,
                color: t.featureAi,
                size: 36,
                iconSize: 20,
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('NPU 运行库', style: t.text.cardTitle),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      subtitle,
                      style: t.text.caption,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.sm),
          Text(
            statusText,
            style: t.text.caption.copyWith(
              height: 1.5,
              color: available ? t.accentStrong : null,
              fontWeight: available ? FontWeight.w600 : null,
            ),
          ),
          if (dispatch == null) ...[
            SizedBox(height: t.space.xxs),
            Text(
              'NPU 加速需要手机厂商提供的 NPU 运行库文件（.so）；APK 未内置各厂商运行库。不兼容时会自动改用 GPU 或 CPU。',
              style: t.text.caption.copyWith(height: 1.5),
            ),
          ],
          SizedBox(height: t.space.sm),
          Wrap(
            spacing: t.space.sm,
            runSpacing: t.space.xs,
            children: [
              PillButton(
                label: dispatch == null ? '导入 NPU 运行库' : '更换文件',
                icon: dispatch == null
                    ? Icons.upload_file_rounded
                    : Icons.swap_horiz_rounded,
                style: PillButtonStyle.secondary,
                onPressed: disabled ? null : onImport,
              ),
              if (dispatch != null)
                PillButton(
                  label: '移除',
                  style: PillButtonStyle.secondary,
                  onPressed: disabled ? null : onRemove,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: t.space.sm,
        vertical: t.space.xxxs,
      ),
      decoration: BoxDecoration(
        color: t.cardMuted,
        borderRadius: BorderRadius.circular(t.radii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: t.textSecondary),
          SizedBox(width: t.space.xxxs),
          Text(label, style: t.text.caption),
        ],
      ),
    );
  }
}
