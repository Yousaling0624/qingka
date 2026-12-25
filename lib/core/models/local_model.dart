/// Local offline recognition model catalog and UI state.
///
/// The app offers three GGUF tiers that run through llama.cpp on-device:
///
/// - [LocalModelTier.standard]: Qwen3.5-2B `UD-Q4_K_XL` plus its
///   `mmproj-F16` vision projector. Handles full meal descriptions, dish
///   estimates, food photos and packaged nutrition-label OCR.
/// - [LocalModelTier.lite]: Qwen3.5-0.8B `UD-Q4_K_XL`, text-only and always
///   non-thinking. Only handles short single-food phrases and dish estimates.
/// - [LocalModelTier.custom]: Qwen3.5-2B fine-tuned on QingKa Chinese-food
///   text data, quantized to `Q4_K_M`, text-only (no vision projector).
///   Handles multi-turn meal descriptions and dish estimates.
///
/// Model files are downloaded on demand from Hugging Face into app-private
/// storage; nothing is bundled in the APK.
library;

enum LocalModelTier { standard, lite, custom }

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
    LocalModelTier.lite => '0.8B 极速档',
    LocalModelTier.custom => '中餐定制 2B',
  };

  String get modelLabel => switch (this) {
    LocalModelTier.standard => 'Qwen3.5-2B',
    LocalModelTier.lite => 'Qwen3.5-0.8B',
    LocalModelTier.custom => 'Qwen3.5-2B · 轻卡微调',
  };

  String get tagline => switch (this) {
    LocalModelTier.standard => 'JSON 更稳，中餐菜名、整餐照片和包装营养表 OCR 都更可靠',
    LocalModelTier.lite => '默认非思考模式，只做短句切词与单品识别，响应更快、内存更低',
    LocalModelTier.custom => '中餐语料微调，家常菜名、份量和口语化描述更贴合中餐习惯',
  };

  String get details => switch (this) {
    LocalModelTier.standard => '支持一句话记录（可多轮增删改）、菜名估算、拍照识别和包装营养表 OCR。',
    LocalModelTier.lite =>
      '仅支持单个食物的文字短句（如「一碗米饭」「两个鸡蛋」）和菜名估算；不支持多轮修改、拍照识别与营养表 OCR。',
    LocalModelTier.custom => '支持一句话记录（可多轮增删改）和菜名估算；暂不支持拍照识别与营养表 OCR。',
  };

  String get sizeLabel => switch (this) {
    LocalModelTier.standard => '约 2.0 GB',
    LocalModelTier.lite => '约 0.53 GB',
    LocalModelTier.custom => '约 1.3 GB',
  };

  String get memoryHint => switch (this) {
    LocalModelTier.standard => '建议 6GB 以上内存',
    LocalModelTier.lite => '建议 3GB 以上内存',
    LocalModelTier.custom => '建议 6GB 以上内存',
  };

  bool get supportsVision => this == LocalModelTier.standard;

  /// Short label describing the text-only scope, e.g. 「仅文字单品」 for
  /// the 0.8B tier and 「仅文字记录与估算」 for the custom tier.
  String get textOnlyScopeLabel =>
      this == LocalModelTier.lite ? '仅文字单品' : '仅文字记录与估算';

  bool get supportsMultiItem => this != LocalModelTier.lite;

  bool get recommended => this == LocalModelTier.standard;

  int get contextSize => switch (this) {
    LocalModelTier.standard || LocalModelTier.custom => 4096,
    LocalModelTier.lite => 2048,
  };

  /// Upper bound for generated tokens. Local decoding is slower than cloud
  /// inference, so recognition prompts stay deliberately tight.
  int get maxOutputTokens => switch (this) {
    LocalModelTier.standard || LocalModelTier.custom => 900,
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

/// Pinned model files. Revisions, sizes and SHA-256 digests match the
/// `unsloth` GGUF repositories; digests are verified by the downloader so a
/// mirror cannot substitute different weights.
class LocalModelCatalog {
  const LocalModelCatalog._();

  static const _standardRepo = 'unsloth/Qwen3.5-2B-GGUF';
  static const _standardRevision = 'f6d5376be1edb4d416d56da11e5397a961aca8ae';
  static const _liteRepo = 'unsloth/Qwen3.5-0.8B-GGUF';
  static const _liteRevision = '6ab461498e2023f6e3c1baea90a8f0fe38ab64d0';
  static const _customRepo = 'yousa0624/qingka-food-qwen35-2b-gguf';
  static const _customRevision = 'a60f451739146c3410f8ca614ccb8683ac697922';
  static const _customFileName = 'QingKa-Food-Qwen3.5-2B-Q4_K_M.gguf';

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
        sizeBytes: 1285213376,
        sha256:
            'fdfd196950363ea7c92d330a7a269cc839b683a559c8f7af4503afc577ac158c',
      ),
    ],
  );

  static LocalModelSpec of(LocalModelTier tier) => switch (tier) {
    LocalModelTier.standard => standard,
    LocalModelTier.lite => lite,
    LocalModelTier.custom => custom,
  };

  static List<LocalModelSpec> get all => [standard, lite, custom];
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

  bool get isDownloading => downloadingTier != null;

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
    );
  }
}
