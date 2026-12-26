/// Local offline recognition model catalog and UI state.
///
/// The app offers four tiers that run on-device through `llamadart`:
///
/// - [LocalModelTier.standard]: Qwen3.5-2B GGUF `UD-Q4_K_XL` plus its
///   `mmproj-F16` vision projector. Handles full meal descriptions, dish
///   estimates, food photos and packaged nutrition-label OCR.
/// - [LocalModelTier.vision]: Qwen3.5-2B with QingKa's Chinese-food vision LoRA
///   merged into the language and vision towers, exported as GGUF `Q4_K_M`
///   plus a `F16` mmproj. Same capabilities as the standard tier.
/// - [LocalModelTier.lite]: Qwen3.5-0.8B GGUF `UD-Q4_K_XL`, text-only and
///   always non-thinking. Only handles short single-food phrases and dish
///   estimates.
/// - [LocalModelTier.custom]: Qwen3.5-2B fine-tuned on QingKa Chinese-food
///   text data, text-only (no vision projector). Handles multi-turn meal
///   descriptions and dish estimates. Ships as a LiteRT-LM `.litertlm` bundle
///   (GPU with CPU fallback on engine creation).
///
/// Model files are downloaded on demand from Hugging Face into app-private
/// storage; nothing is bundled in the APK.
library;

enum LocalModelTier { standard, vision, lite, custom }

/// Preferred execution device for local inference.
///
/// [auto] asks for GPU acceleration first and falls back to CPU when the
/// device or runtime cannot use it. [npu] asks for the phone's NPU first
/// (currently only LiteRT-LM bundles with a vendor dispatch library), then
/// falls back to GPU and finally CPU. [cpu] skips accelerator attempts
/// entirely.
enum LocalModelAccelerator { auto, npu, cpu }

extension LocalModelAcceleratorInfo on LocalModelAccelerator {
  String get label => switch (this) {
    LocalModelAccelerator.auto => 'GPU 优先',
    LocalModelAccelerator.npu => 'NPU 优先',
    LocalModelAccelerator.cpu => '仅 CPU',
  };

  String get description => switch (this) {
    LocalModelAccelerator.auto => '优先用手机 GPU 加速推理（Android GGUF 先试 Vulkan、再试 OpenCL，.litertlm 走 LiteRT-LM GPU）；设备不支持或初始化失败时自动回退 CPU。',
    LocalModelAccelerator.npu => '优先用手机 NPU 推理：目前仅「中餐定制 2B」（.litertlm）在导入厂商 NPU 运行库后支持，GGUF 档位会跳过 NPU；NPU 不可用或初始化失败时自动回退 GPU，再回退 CPU。',
    LocalModelAccelerator.cpu => '始终用 CPU 推理，最稳妥但更慢、更耗电。',
  };
}

/// How much of the device's compute local inference may take.
///
/// [balanced] keeps CPU cores and GPU time free for the Flutter UI so
/// recognition runs smoothly without freezing the screen. [performance]
/// saturates the accelerator for the fastest possible reply.
enum LocalModelPerformanceMode { balanced, performance }

extension LocalModelPerformanceModeInfo on LocalModelPerformanceMode {
  String get label => switch (this) {
    LocalModelPerformanceMode.balanced => '均衡',
    LocalModelPerformanceMode.performance => '性能优先',
  };

  String get description => switch (this) {
    LocalModelPerformanceMode.balanced => '给界面留出余量：GGUF 最多用一半 CPU 核心（不超过 4 个），并把约四分之三的层放到 GPU，其余留在 CPU；推理略慢，但刷页面和输入更顺滑。',
    LocalModelPerformanceMode.performance =>
      '尽量占满 GPU / CPU 加速推理，速度最快，但推理期间界面可能卡顿、发热更明显。',
  };
}

/// Device actually running the loaded local model.
enum LocalModelDevice { cpu, gpu, npu }

extension LocalModelDeviceInfo on LocalModelDevice {
  String get label => switch (this) {
    LocalModelDevice.cpu => 'CPU',
    LocalModelDevice.gpu => 'GPU',
    LocalModelDevice.npu => 'NPU',
  };
}

/// Preferred endpoint for downloading model files. The other endpoint is
/// always kept as an automatic fallback.
enum LocalModelDownloadSource { domestic, huggingFace }

extension LocalModelDownloadSourceInfo on LocalModelDownloadSource {
  String get label => switch (this) {
    LocalModelDownloadSource.domestic => '国内镜像',
    LocalModelDownloadSource.huggingFace => 'Hugging Face',
  };

  String get host => switch (this) {
    LocalModelDownloadSource.domestic => 'hf-mirror.com',
    LocalModelDownloadSource.huggingFace => 'huggingface.co',
  };

  String get fallbackHost => switch (this) {
    LocalModelDownloadSource.domestic => 'huggingface.co',
    LocalModelDownloadSource.huggingFace => 'hf-mirror.com',
  };
}

extension LocalModelTierInfo on LocalModelTier {
  String get label => switch (this) {
    LocalModelTier.standard => '2B 主力档',
    LocalModelTier.vision => '视觉微调 2B',
    LocalModelTier.lite => '0.8B 极速档',
    LocalModelTier.custom => '中餐定制 2B',
  };

  String get modelLabel => switch (this) {
    LocalModelTier.standard => 'Qwen3.5-2B',
    LocalModelTier.vision => 'Qwen3.5-2B · 轻卡视觉 LoRA',
    LocalModelTier.lite => 'Qwen3.5-0.8B',
    LocalModelTier.custom => 'Qwen3.5-2B · 轻卡微调',
  };

  String get tagline => switch (this) {
    LocalModelTier.standard => 'JSON 更稳，中餐菜名、整餐照片和包装营养表 OCR 都更可靠',
    LocalModelTier.vision => '中餐照片 LoRA 微调，整餐拍照、菜名估算与营养表 OCR 更贴合轻卡',
    LocalModelTier.lite => '默认非思考模式，只做短句切词与单品识别，响应更快、内存更低',
    LocalModelTier.custom => '中餐语料微调，家常菜名、份量和口语化描述更贴合中餐习惯',
  };

  String get details => switch (this) {
    LocalModelTier.standard => '支持一句话记录（可多轮增删改）、菜名估算、拍照识别和包装营养表 OCR。',
    LocalModelTier.vision =>
      '支持一句话记录（可多轮增删改）、菜名估算、拍照识别和包装营养表 OCR；已合并轻卡中餐视觉 LoRA。',
    LocalModelTier.lite =>
      '仅支持单个食物的文字短句（如「一碗米饭」「两个鸡蛋」）和菜名估算；不支持多轮修改、拍照识别与营养表 OCR。',
    LocalModelTier.custom => '支持一句话记录（可多轮增删改）和菜名估算；暂不支持拍照识别与营养表 OCR。',
  };

  String get sizeLabel => switch (this) {
    LocalModelTier.standard => '约 2.0 GB',
    LocalModelTier.vision => '约 1.9 GB',
    LocalModelTier.lite => '约 0.53 GB',
    LocalModelTier.custom => '约 2.0 GB',
  };

  String get memoryHint => switch (this) {
    LocalModelTier.standard => '建议 6GB 以上内存',
    LocalModelTier.vision => '建议 6GB 以上内存',
    LocalModelTier.lite => '建议 3GB 以上内存',
    LocalModelTier.custom => '建议 6GB 以上内存',
  };

  bool get supportsVision =>
      this == LocalModelTier.standard || this == LocalModelTier.vision;

  /// Whether a custom GGUF LoRA adapter can be stacked on this tier. Only the
  /// standard 2B llama.cpp tier shares the base weights the adapter was
  /// trained against; the vision and LiteRT-LM bundles already merge their LoRA.
  bool get supportsCustomLora => this == LocalModelTier.standard;

  /// Short label describing the text-only scope, e.g. 「仅文字单品」 for
  /// the 0.8B tier and 「仅文字记录与估算」 for the custom tier.
  String get textOnlyScopeLabel =>
      this == LocalModelTier.lite ? '仅文字单品' : '仅文字记录与估算';

  bool get supportsMultiItem => this != LocalModelTier.lite;

  bool get recommended => this == LocalModelTier.standard;

  int get contextSize => switch (this) {
    LocalModelTier.standard ||
    LocalModelTier.vision ||
    LocalModelTier.custom => 4096,
    LocalModelTier.lite => 2048,
  };

  /// Upper bound for generated tokens. Local decoding is slower than cloud
  /// inference, so recognition prompts stay deliberately tight.
  int get maxOutputTokens => switch (this) {
    LocalModelTier.standard ||
    LocalModelTier.vision ||
    LocalModelTier.custom => 900,
    LocalModelTier.lite => 300,
  };
}

class LocalModelFileSpec {
  const LocalModelFileSpec({
    required this.fileName,
    required this.url,
    required this.mirrorUrl,
    required this.sizeBytes,
    required this.sha256,
  });

  final String fileName;
  final String url;
  final String mirrorUrl;
  final int sizeBytes;
  final String sha256;

  /// Download URLs ordered by the selected [source]; the other endpoint is
  /// appended as an automatic fallback.
  List<Uri> downloadUris(LocalModelDownloadSource source) {
    final primary = source == LocalModelDownloadSource.domestic
        ? mirrorUrl
        : url;
    final fallback = source == LocalModelDownloadSource.domestic
        ? url
        : mirrorUrl;
    return [Uri.parse(primary), Uri.parse(fallback)];
  }

  /// Every known URL for this file, primary sources first, without duplicates.
  List<Uri> get allDownloadUris {
    final result = <Uri>[];
    for (final source in LocalModelDownloadSource.values) {
      for (final uri in downloadUris(source)) {
        if (!result.contains(uri)) result.add(uri);
      }
    }
    return result;
  }
}

class LocalModelSpec {
  const LocalModelSpec({required this.tier, required this.files});

  final LocalModelTier tier;

  /// The GGUF weights first, followed by the optional multimodal projector.
  final List<LocalModelFileSpec> files;

  LocalModelFileSpec get modelFile => files.first;

  LocalModelFileSpec? get projectorFile => files.length > 1 ? files[1] : null;

  int get totalBytes => files.fold(0, (sum, file) => sum + file.sizeBytes);
}

/// Pinned model files. The standard and lite tiers track `unsloth` GGUF
/// repositories; the vision tier is QingKa's vision-LoRA-merged GGUF pair and
/// the custom tier is QingKa's fine-tuned LiteRT-LM GPU bundle. Digests are
/// verified by the downloader so a mirror cannot substitute different weights.
class LocalModelCatalog {
  const LocalModelCatalog._();

  static const _standardRepo = 'unsloth/Qwen3.5-2B-GGUF';
  static const _standardRevision = 'f6d5376be1edb4d416d56da11e5397a961aca8ae';
  static const _visionRepo = 'yousa0624/qingka-food-vision-2b-gguf';
  static const _visionRevision = '7ca819ac7105469e9899acabb02df6ac8ed2da2e';
  static const _liteRepo = 'unsloth/Qwen3.5-0.8B-GGUF';
  static const _liteRevision = '6ab461498e2023f6e3c1baea90a8f0fe38ab64d0';
  static const _customRepo = 'yousa0624/qingka-food-qwen35-2b-litertlm';
  static const _customRevision = '04111b0fc4862fdbf46121e88143327a04442a63';
  static const _customFileName = 'QingKa-Food-Qwen3.5-2B-GPU.litertlm';
  static const _textLoraRepo = 'yousa0624/qingka-food-qwen35-2b-lora-gguf';
  static const _textLoraRevision = '5fb3a40fb4d9061d0a3cd2c3e37804dd1e8da61a';
  static const _textLoraFileName = 'QingKa-Food-Text-LoRA-F16.gguf';

  static String _hfUrl(String repo, String revision, String file) =>
      'https://huggingface.co/$repo/resolve/$revision/$file';

  static String _mirrorUrl(String repo, String revision, String file) =>
      'https://hf-mirror.com/$repo/resolve/$revision/$file';

  static final LocalModelSpec standard = LocalModelSpec(
    tier: LocalModelTier.standard,
    files: [
      LocalModelFileSpec(
        fileName: 'Qwen3.5-2B-UD-Q4_K_XL.gguf',
        url: _hfUrl(
          _standardRepo,
          _standardRevision,
          'Qwen3.5-2B-UD-Q4_K_XL.gguf',
        ),
        mirrorUrl: _mirrorUrl(
          _standardRepo,
          _standardRevision,
          'Qwen3.5-2B-UD-Q4_K_XL.gguf',
        ),
        sizeBytes: 1339752704,
        sha256:
            '0af96165ea615bea39a04118d63f0b6d35908aea850ee4a51aa6151d851b8b35',
      ),
      LocalModelFileSpec(
        fileName: 'mmproj-F16.gguf',
        url: _hfUrl(_standardRepo, _standardRevision, 'mmproj-F16.gguf'),
        mirrorUrl: _mirrorUrl(
          _standardRepo,
          _standardRevision,
          'mmproj-F16.gguf',
        ),
        sizeBytes: 668227264,
        sha256:
            '7035e9cb8d7c6a9681d07eef9a364783e86ea4cd73faab2eabb4f43a101830c7',
      ),
    ],
  );

  static final LocalModelSpec vision = LocalModelSpec(
    tier: LocalModelTier.vision,
    files: [
      LocalModelFileSpec(
        fileName: 'QingKa-Food-Vision-2B-Q4_K_M.gguf',
        url: _hfUrl(
          _visionRepo,
          _visionRevision,
          'QingKa-Food-Vision-2B-Q4_K_M.gguf',
        ),
        mirrorUrl: _mirrorUrl(
          _visionRepo,
          _visionRevision,
          'QingKa-Food-Vision-2B-Q4_K_M.gguf',
        ),
        sizeBytes: 1322981760,
        sha256:
            '99f480ef36a36eeecc6a3ead514debb7c89d46caf35b1c714d5eaf4a3e936a91',
      ),
      LocalModelFileSpec(
        fileName: 'QingKa-Food-Vision-2B-mmproj-F16.gguf',
        url: _hfUrl(
          _visionRepo,
          _visionRevision,
          'QingKa-Food-Vision-2B-mmproj-F16.gguf',
        ),
        mirrorUrl: _mirrorUrl(
          _visionRepo,
          _visionRevision,
          'QingKa-Food-Vision-2B-mmproj-F16.gguf',
        ),
        sizeBytes: 668226592,
        sha256:
            '005b1ab556993e8dfaf4cf9e620176c026ca07562d4e73bd4c7c03c8e31182e9',
      ),
    ],
  );

  static final LocalModelSpec lite = LocalModelSpec(
    tier: LocalModelTier.lite,
    files: [
      LocalModelFileSpec(
        fileName: 'Qwen3.5-0.8B-UD-Q4_K_XL.gguf',
        url: _hfUrl(_liteRepo, _liteRevision, 'Qwen3.5-0.8B-UD-Q4_K_XL.gguf'),
        mirrorUrl: _mirrorUrl(
          _liteRepo,
          _liteRevision,
          'Qwen3.5-0.8B-UD-Q4_K_XL.gguf',
        ),
        sizeBytes: 558772480,
        sha256:
            '3177ebd67afe4438374da19e690bc1b98756f7e0fea9240e1be404336156a7b5',
      ),
    ],
  );

  static final LocalModelSpec custom = LocalModelSpec(
    tier: LocalModelTier.custom,
    files: [
      LocalModelFileSpec(
        fileName: _customFileName,
        url: _hfUrl(_customRepo, _customRevision, _customFileName),
        mirrorUrl: _mirrorUrl(_customRepo, _customRevision, _customFileName),
        sizeBytes: 2045526016,
        sha256:
            'ad81cbd01cf3912604d17dd6b5aca2a363e8a6304804c9e08eb6f0dfe58c20be',
      ),
    ],
  );

  static LocalModelSpec of(LocalModelTier tier) => switch (tier) {
    LocalModelTier.standard => standard,
    LocalModelTier.vision => vision,
    LocalModelTier.lite => lite,
    LocalModelTier.custom => custom,
  };

  static List<LocalModelSpec> get all => [
    for (final tier in LocalModelTier.values) of(tier),
  ];

  /// Bounds and limits for the user-imported GGUF LoRA adapter.
  static const double loraMinScale = 0.1;
  static const double loraMaxScale = 1.5;
  static const double loraScaleStep = 0.1;
  static const double loraDefaultScale = 1.0;
  static const int loraMaxBytes = 1024 * 1024 * 1024;

  /// First-party GGUF LoRA adapter offered for one-tap download. It stacks on
  /// the standard 2B tier, which shares the base weights it was trained on.
  static final LocalLoraPreset textLora = LocalLoraPreset(
    id: 'qingka-text-2b',
    displayName: '轻卡中餐文本 LoRA',
    description: '用轻卡中餐营养文本语料微调（r=16，α=16），增强一句话记录与菜名估算；下载后自动启用到「2B 主力档」。',
    file: LocalModelFileSpec(
      fileName: _textLoraFileName,
      url: _hfUrl(_textLoraRepo, _textLoraRevision, _textLoraFileName),
      mirrorUrl: _mirrorUrl(
        _textLoraRepo,
        _textLoraRevision,
        _textLoraFileName,
      ),
      sizeBytes: 33664640,
      sha256:
          'd02dfaeed4f782adabd089a409d5956a269b5645599633bced25f168fa21f6a8',
    ),
  );

  static List<LocalLoraPreset> get loraPresets => [textLora];

  static LocalLoraPreset? loraPresetById(String? id) {
    if (id == null) return null;
    for (final preset in loraPresets) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  /// Upper bound for one imported vendor NPU runtime library.
  static const int npuLibraryMaxBytes = 512 * 1024 * 1024;
}

/// Whether [name] is a LiteRT NPU vendor dispatcher that LiteRT-LM loads.
bool isNpuDispatcherFileName(String name) =>
    RegExp(r'^libLiteRt.*Dispatch.*\.so$').hasMatch(name);

/// Whether [name] is a LiteRT NPU vendor compiler plugin.
bool isNpuCompilerPluginFileName(String name) =>
    RegExp(r'^libLiteRt.*CompilerPlugin.*\.so$').hasMatch(name);

/// User-imported vendor NPU runtime libraries stored in app-private storage.
class LocalNpuDispatch {
  const LocalNpuDispatch({
    required this.directoryPath,
    required this.fileNames,
    required this.sizeBytes,
  });

  /// App-private directory handed to LiteRT-LM as `dispatchLibDir`.
  final String directoryPath;

  /// Imported library basenames, sorted.
  final List<String> fileNames;

  final int sizeBytes;

  /// First imported dispatcher name, or the first library for display.
  String get primaryFileName {
    for (final name in fileNames) {
      if (isNpuDispatcherFileName(name)) return name;
    }
    return fileNames.isEmpty ? '' : fileNames.first;
  }

  bool get hasDispatcher => fileNames.any(isNpuDispatcherFileName);
}

/// A GGUF LoRA adapter preset the app can download and enable directly.
class LocalLoraPreset {
  const LocalLoraPreset({
    required this.id,
    required this.displayName,
    required this.description,
    required this.file,
  });

  /// Stable identifier stored alongside the downloaded adapter.
  final String id;

  final String displayName;
  final String description;
  final LocalModelFileSpec file;

  int get sizeBytes => file.sizeBytes;
}

/// GGUF LoRA adapter stored in app-private storage, either imported from a
/// local file or downloaded from a [LocalLoraPreset].
class LocalLoraAdapter {
  const LocalLoraAdapter({
    required this.fileName,
    required this.path,
    required this.sizeBytes,
    this.presetId,
  });

  /// Original file name shown in the UI.
  final String fileName;

  /// Local `.gguf` path handed to llama.cpp when loading the 2B tier.
  final String path;

  final int sizeBytes;

  /// [LocalLoraPreset.id] when the adapter was downloaded from the catalog,
  /// or null for a user-imported file.
  final String? presetId;
}

/// Snapshot of local model installation, download and load state.
class LocalModelState {
  const LocalModelState({
    this.initialized = false,
    this.supported = true,
    this.unsupportedReason,
    this.selectedTier = LocalModelTier.standard,
    this.installedTiers = const <LocalModelTier>{},
    this.downloadingTier,
    this.downloadProgress = 0,
    this.downloadReceivedBytes = 0,
    this.downloadTotalBytes = 0,
    this.loadingTier,
    this.loadedTier,
    this.downloadError,
    this.loadError,
    this.downloadSource = LocalModelDownloadSource.domestic,
    this.accelerator = LocalModelAccelerator.auto,
    this.performanceMode = LocalModelPerformanceMode.balanced,
    this.loadedDevice,
    this.fellBackToCpu = false,
    this.fellBackFromNpu = false,
    this.npuDispatch,
    this.npuAvailable = false,
    this.npuVendor,
    this.npuProbeMessage,
    this.loraAdapter,
    this.loraEnabled = true,
    this.loraScale = LocalModelCatalog.loraDefaultScale,
    this.downloadingLoraId,
    this.loraDownloadProgress = 0,
    this.loraDownloadReceivedBytes = 0,
    this.loraDownloadTotalBytes = 0,
  });

  static const _sentinel = Object();

  final bool initialized;
  final bool supported;
  final String? unsupportedReason;
  final LocalModelTier selectedTier;
  final Set<LocalModelTier> installedTiers;
  final LocalModelTier? downloadingTier;
  final double downloadProgress;
  final int downloadReceivedBytes;
  final int downloadTotalBytes;
  final LocalModelTier? loadingTier;
  final LocalModelTier? loadedTier;
  final String? downloadError;
  final String? loadError;

  /// Preferred download endpoint; defaults to the domestic mirror.
  final LocalModelDownloadSource downloadSource;

  /// Preferred inference device; defaults to GPU-first with CPU fallback.
  final LocalModelAccelerator accelerator;

  /// How much CPU/GPU headroom inference may take; defaults to balanced so
  /// the UI stays responsive while generating.
  final LocalModelPerformanceMode performanceMode;

  /// Device the currently loaded model actually runs on, or null when no
  /// model is loaded.
  final LocalModelDevice? loadedDevice;

  /// True when GPU-first mode fell back to CPU for the loaded model.
  final bool fellBackToCpu;

  /// True when NPU-first mode could not run on the NPU and fell back to GPU
  /// or CPU.
  final bool fellBackFromNpu;

  /// Imported vendor NPU runtime libraries, or null when none are stored.
  final LocalNpuDispatch? npuDispatch;

  /// Whether the NPU dispatch probe found a usable vendor runtime.
  final bool npuAvailable;

  /// Vendor inferred from the NPU dispatcher, e.g. `Qualcomm`.
  final String? npuVendor;

  /// Friendly reason the NPU is unavailable, or null when it is usable.
  final String? npuProbeMessage;

  /// Imported GGUF LoRA adapter, or null when none is stored.
  final LocalLoraAdapter? loraAdapter;

  /// Whether the imported adapter is applied when loading the 2B tier.
  final bool loraEnabled;

  /// Adapter strength handed to llama.cpp (between the catalog min and max).
  final double loraScale;

  /// [LocalLoraPreset.id] currently being downloaded, or null.
  final String? downloadingLoraId;
  final double loraDownloadProgress;
  final int loraDownloadReceivedBytes;
  final int loraDownloadTotalBytes;

  bool get hasLora => loraAdapter != null;

  /// True when an imported adapter will be applied to the 2B tier.
  bool get isLoraActive => loraAdapter != null && loraEnabled;

  bool get isDownloading =>
      downloadingTier != null || downloadingLoraId != null;

  bool get isDownloadingLora => downloadingLoraId != null;

  bool isDownloadingLoraPreset(LocalLoraPreset preset) =>
      downloadingLoraId == preset.id;

  /// True when the stored adapter came from [preset].
  bool isLoraPresetInstalled(LocalLoraPreset preset) =>
      loraAdapter?.presetId == preset.id;

  bool get isLoading => loadingTier != null;

  bool get isSelectedInstalled => installedTiers.contains(selectedTier);

  /// True when the selected tier can serve offline recognition. Loading is
  /// lazy, so this only requires a supported device and downloaded files.
  bool get isReady => initialized && supported && isSelectedInstalled;

  bool isInstalled(LocalModelTier tier) => installedTiers.contains(tier);

  bool isDownloadingTier(LocalModelTier tier) => downloadingTier == tier;

  bool isLoadingTier(LocalModelTier tier) => loadingTier == tier;

  bool isLoadedTier(LocalModelTier tier) => loadedTier == tier;

  double get downloadFraction => downloadProgress.clamp(0.0, 1.0);

  double get loraDownloadFraction => loraDownloadProgress.clamp(0.0, 1.0);

  LocalModelState copyWith({
    bool? initialized,
    bool? supported,
    Object? unsupportedReason = _sentinel,
    LocalModelTier? selectedTier,
    Set<LocalModelTier>? installedTiers,
    Object? downloadingTier = _sentinel,
    double? downloadProgress,
    int? downloadReceivedBytes,
    int? downloadTotalBytes,
    Object? loadingTier = _sentinel,
    Object? loadedTier = _sentinel,
    Object? downloadError = _sentinel,
    Object? loadError = _sentinel,
    LocalModelDownloadSource? downloadSource,
    LocalModelAccelerator? accelerator,
    LocalModelPerformanceMode? performanceMode,
    Object? loadedDevice = _sentinel,
    bool? fellBackToCpu,
    bool? fellBackFromNpu,
    Object? npuDispatch = _sentinel,
    bool? npuAvailable,
    Object? npuVendor = _sentinel,
    Object? npuProbeMessage = _sentinel,
    Object? loraAdapter = _sentinel,
    bool? loraEnabled,
    double? loraScale,
    Object? downloadingLoraId = _sentinel,
    double? loraDownloadProgress,
    int? loraDownloadReceivedBytes,
    int? loraDownloadTotalBytes,
  }) {
    return LocalModelState(
      initialized: initialized ?? this.initialized,
      supported: supported ?? this.supported,
      unsupportedReason: identical(unsupportedReason, _sentinel)
          ? this.unsupportedReason
          : unsupportedReason as String?,
      selectedTier: selectedTier ?? this.selectedTier,
      installedTiers: installedTiers ?? this.installedTiers,
      downloadingTier: identical(downloadingTier, _sentinel)
          ? this.downloadingTier
          : downloadingTier as LocalModelTier?,
      downloadProgress: downloadProgress ?? this.downloadProgress,
      downloadReceivedBytes:
          downloadReceivedBytes ?? this.downloadReceivedBytes,
      downloadTotalBytes: downloadTotalBytes ?? this.downloadTotalBytes,
      loadingTier: identical(loadingTier, _sentinel)
          ? this.loadingTier
          : loadingTier as LocalModelTier?,
      loadedTier: identical(loadedTier, _sentinel)
          ? this.loadedTier
          : loadedTier as LocalModelTier?,
      downloadError: identical(downloadError, _sentinel)
          ? this.downloadError
          : downloadError as String?,
      loadError: identical(loadError, _sentinel)
          ? this.loadError
          : loadError as String?,
      downloadSource: downloadSource ?? this.downloadSource,
      accelerator: accelerator ?? this.accelerator,
      performanceMode: performanceMode ?? this.performanceMode,
      loadedDevice: identical(loadedDevice, _sentinel)
          ? this.loadedDevice
          : loadedDevice as LocalModelDevice?,
      fellBackToCpu: fellBackToCpu ?? this.fellBackToCpu,
      fellBackFromNpu: fellBackFromNpu ?? this.fellBackFromNpu,
      npuDispatch: identical(npuDispatch, _sentinel)
          ? this.npuDispatch
          : npuDispatch as LocalNpuDispatch?,
      npuAvailable: npuAvailable ?? this.npuAvailable,
      npuVendor: identical(npuVendor, _sentinel)
          ? this.npuVendor
          : npuVendor as String?,
      npuProbeMessage: identical(npuProbeMessage, _sentinel)
          ? this.npuProbeMessage
          : npuProbeMessage as String?,
      loraAdapter: identical(loraAdapter, _sentinel)
          ? this.loraAdapter
          : loraAdapter as LocalLoraAdapter?,
      loraEnabled: loraEnabled ?? this.loraEnabled,
      loraScale: loraScale ?? this.loraScale,
      downloadingLoraId: identical(downloadingLoraId, _sentinel)
          ? this.downloadingLoraId
          : downloadingLoraId as String?,
      loraDownloadProgress: loraDownloadProgress ?? this.loraDownloadProgress,
      loraDownloadReceivedBytes:
          loraDownloadReceivedBytes ?? this.loraDownloadReceivedBytes,
      loraDownloadTotalBytes:
          loraDownloadTotalBytes ?? this.loraDownloadTotalBytes,
    );
  }
}
