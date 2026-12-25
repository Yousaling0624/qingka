import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/local_model.dart';
import '../../core/providers.dart';
import '../../core/services/local_model_runtime.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

String formatModelBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  final mb = bytes / (1024 * 1024);
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
  return '${mb.round()} MB';
}

class LocalModelScreen extends ConsumerStatefulWidget {
  const LocalModelScreen({super.key});

  @override
  ConsumerState<LocalModelScreen> createState() => _LocalModelScreenState();
}

class _LocalModelScreenState extends ConsumerState<LocalModelScreen> {
  bool _busy = false;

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
          '将下载 ${tier.modelLabel}（${tier.sizeLabel}）到本机；'
          '文件只保存在本机，不写入备份或同步。建议连接 Wi-Fi 并预留足够存储空间。',
      confirmLabel: '开始下载',
    );
    if (!ok || !mounted) return;
    await _run(
      () => ref.read(localModelProvider.notifier).download(tier),
      '下载失败',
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
      if (ref.read(localModelProvider).isDownloading) {
        showAppSnack(context, '模型下载中，请等待完成或取消后再切换下载源', error: true);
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
      final message = ref.read(localModelProvider).isDownloading
          ? '模型下载中，请等待完成或取消后再切换加速方式'
          : '请等待当前操作完成后再切换加速方式';
      showAppSnack(context, message, error: true);
      return;
    }
    await _run(
      () => ref.read(localModelProvider.notifier).setAccelerator(accelerator),
      '切换加速方式失败',
    );
  }

  Future<void> _delete(LocalModelTier tier) async {
    final ok = await confirmAction(
      context,
      title: '删除${tier.label}？',
      message:
          '会删除已下载的 ${tier.modelLabel} 模型文件（${tier.sizeLabel}）；'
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

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final state = ref.watch(localModelProvider);

    return AppDetailScaffold(
      title: '本地模型',
      onBack: () => context.pop(),
      children: [
        AppCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FeatureIcon(
                icon: Icons.offline_bolt_rounded,
                color: t.featureAi,
                size: 36,
                iconSize: 20,
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('不连 API 也能识别', style: t.text.cardTitle),
                    SizedBox(height: t.space.xxs),
                    Text(
                      '本地模型在手机上离线运行，图片和文字不会上传。可在「AI 功能」切换云端 API / 本地模型；未配置 API Key 或云端请求失败时，会按当前档位能力自动回退（2B 主力档支持拍照、营养表和文字，0.8B 极速档仅文字单品，中餐定制档支持文字多轮记录）。',
                      style: t.text.caption.copyWith(height: 1.55),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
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
        SizedBox(height: t.space.xl),
        const AppSectionTitle(title: '加速方式', subtitle: 'GPU 更快更省电，失败时自动回退 CPU'),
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
            '${state.fellBackToCpu ? '（GPU 不可用，已自动回退 CPU）' : ''}',
            style: t.text.caption.copyWith(
              color: t.accentStrong,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        SizedBox(height: t.space.xl),
        const AppSectionTitle(title: '选择档位', subtitle: '同一时间只加载一个模型，下载后可随时切换'),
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
        else
          for (final tier in LocalModelTier.values) ...[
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
        SizedBox(height: t.space.sm),
        const AppSectionTitle(title: '说明'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _NoteLine(
                icon: Icons.wifi_rounded,
                text: '模型默认从国内镜像 hf-mirror.com 下载，失败时自动尝试 Hugging Face 官方源，也可在上方切换优先源；下载后校验 SHA-256，需预留约 2.1 GB 空间。',
              ),
              SizedBox(height: t.space.sm),
              const _NoteLine(
                icon: Icons.phone_android_rounded,
                text: '首次识别会先载入模型，需要几秒；2B 模型建议 6GB 以上内存，低配手机可选 0.8B 极速档（仅文字单品，不支持拍照或营养表 OCR）。',
              ),
              SizedBox(height: t.space.sm),
              const _NoteLine(
                icon: Icons.speed_rounded,
                text: '默认优先 GPU 加速：Android 上 GGUF 走 Vulkan，.litertlm 走 LiteRT-LM GPU；设备不支持或初始化失败时自动回退 CPU。遇到发热、闪退或输出异常可切换「仅 CPU」。',
              ),
              SizedBox(height: t.space.sm),
              const _NoteLine(
                icon: Icons.lock_outline_rounded,
                text: '本地模型文件只保存在应用私有目录，不写入备份和 WebDAV 同步；清空本机数据时会一并删除。',
              ),
            ],
          ),
        ),
      ],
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
      status = '正在载入内存…';
      statusColor = t.accentStrong;
    } else if (installed && selected) {
      status = loaded ? '当前使用 · 已载入内存' : '当前使用 · 已下载';
      statusColor = t.accentStrong;
    } else if (installed) {
      status = '已下载 · 未使用';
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
            children: [
              Expanded(
                child: Wrap(
                  spacing: t.space.xs,
                  runSpacing: t.space.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(tier.label, style: t.text.cardTitle),
                    Text(
                      tier.modelLabel,
                      style: t.text.caption.copyWith(color: t.textSecondary),
                    ),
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
          SizedBox(height: t.space.xxs),
          Text(tier.details, style: t.text.caption.copyWith(height: 1.5)),
          SizedBox(height: t.space.sm),
          Wrap(
            spacing: t.space.xs,
            runSpacing: t.space.xxs,
            children: [
              _MetaChip(icon: Icons.sd_storage_rounded, label: tier.sizeLabel),
              _MetaChip(icon: Icons.memory_rounded, label: tier.memoryHint),
              _MetaChip(
                icon: Icons.visibility_rounded,
                label: tier.supportsVision ? '支持拍照 / 营养表' : '仅文字',
              ),
              if (loaded && state.loadedDevice != null)
                _MetaChip(
                  icon: Icons.speed_rounded,
                  label: _deviceChipLabel(
                    state.loadedDevice!,
                    fellBack: state.fellBackToCpu,
                  ),
                ),
            ],
          ),
          if (downloading) ...[
            SizedBox(height: t.space.md),
            ProgressBar(value: state.downloadFraction, color: t.accentStrong),
            SizedBox(height: t.space.xs),
            Text(
              '${formatModelBytes(state.downloadReceivedBytes)} / '
              '${formatModelBytes(state.downloadTotalBytes)}'
              '${tier == LocalModelTier.standard ? '（含视觉投影文件）' : ''}',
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

String _deviceChipLabel(LocalModelDevice device, {required bool fellBack}) {
  return switch (device) {
    LocalModelDevice.gpu => 'GPU 加速',
    LocalModelDevice.npu => 'NPU 加速',
    LocalModelDevice.cpu => fellBack ? 'CPU（GPU 已回退）' : 'CPU 推理',
  };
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

class _NoteLine extends StatelessWidget {
  const _NoteLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 15, color: t.textTertiary),
        ),
        SizedBox(width: t.space.xs),
        Expanded(
          child: Text(text, style: t.text.caption.copyWith(height: 1.5)),
        ),
      ],
    );
  }
}
