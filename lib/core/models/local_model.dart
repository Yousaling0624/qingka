/// Local offline recognition model catalog and UI state.
///
/// The app offers four tiers that run on-device through `llamadart`:
///
/// - [LocalModelTier.standard]: Qwen3.5-2B GGUF `UD-Q4_K_XL` plus its
///   `mmproj-F16` vision projector. Handles full meal descriptions, dish
///   estimates, food photos and packaged nutrition-label OCR.
/// - [LocalModelTier.vision]: Qwen3.5-2B with QingKa's route-3
///   full-modality Chinese-food vision LoRA (282 modules: 96 vision-tower +
///   186 language) merged into the base weights, exported as GGUF `Q4_K_M`
///   plus a refreshed `F16` vision-tower mmproj. Same capabilities as the
///   standard tier.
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
    LocalModelAccelerator.auto => '自动优先用手机 GPU 加速；设备不支持或失败时改用 CPU。',
    LocalModelAccelerator.npu => '优先用手机 NPU 加速（支持 NPU 的机型可一键自动适配，当前由「中餐定制 2B」等 LiteRT-LM 档位使用）；其余档位或机型自动使用 GPU / CPU。',
    LocalModelAccelerator.cpu => '只用 CPU 识别，最稳妥但更慢、更耗电。',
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
    LocalModelPerformanceMode.balanced => '给手机留出余量：识别稍慢一点，但刷页面和打字更流畅。',
    LocalModelPerformanceMode.performance => '优先追求速度：识别更快，但可能发热或让界面变卡。',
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

/// Phone SoC vendor used to pick the matching LiteRT NPU runtime.
enum LocalNpuVendor { qualcomm, mediaTek, googleTensor, samsung, unknown }

extension LocalNpuVendorInfo on LocalNpuVendor {
  String get label => switch (this) {
    LocalNpuVendor.qualcomm => 'Qualcomm',
    LocalNpuVendor.mediaTek => 'MediaTek',
    LocalNpuVendor.googleTensor => 'Google Tensor',
    LocalNpuVendor.samsung => 'Samsung',
    LocalNpuVendor.unknown => '未知厂商',
  };

  /// Human-friendly chip family prefix used in the local model screen.
  String get chipPrefix => switch (this) {
    LocalNpuVendor.qualcomm => '高通骁龙',
    LocalNpuVendor.mediaTek => '联发科天玑',
    LocalNpuVendor.googleTensor => 'Google Tensor',
    LocalNpuVendor.samsung => '三星 Exynos',
    LocalNpuVendor.unknown => '',
  };
}

/// Device facts reported by the platform bridge on Android.
///
/// The local model service uses them to detect the phone's SoC and pick the
/// matching official LiteRT NPU runtime for one-tap adaptation.
class LocalDeviceInfo {
  const LocalDeviceInfo({
    this.manufacturer,
    this.model,
    this.socManufacturer,
    this.socModel,
    this.boardPlatform,
    this.board,
    this.hardware,
    this.sdkInt,
    this.buildId,
  });

  factory LocalDeviceInfo.fromMap(Map<Object?, Object?> map) {
    final rawSdk = map['sdkInt'];
    return LocalDeviceInfo(
      manufacturer: _string(map['manufacturer']),
      model: _string(map['model']),
      socManufacturer: _string(map['socManufacturer']),
      socModel: _string(map['socModel']),
      boardPlatform: _string(map['boardPlatform']),
      board: _string(map['board']),
      hardware: _string(map['hardware']),
      sdkInt: rawSdk is num ? rawSdk.toInt() : int.tryParse('$rawSdk'),
      buildId: _string(map['buildId']),
    );
  }

  final String? manufacturer;
  final String? model;
  final String? socManufacturer;
  final String? socModel;
  final String? boardPlatform;
  final String? board;
  final String? hardware;
  final int? sdkInt;
  final String? buildId;

  static String? _string(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String _norm(String? value) => (value ?? '').trim().toLowerCase();

  static final RegExp _qualcommModel = RegExp(r'^(sm|sdm|msm|qcs|qcm)\d');
  static final RegExp _mediatekModel = RegExp(r'^mt\d');
  static final RegExp _exynosModel = RegExp(r'^s5e');

  static const _qualcommPlatforms = {
    'kona',
    'lahaina',
    'taro',
    'kalama',
    'pineapple',
    'sun',
    'crow',
    'volcano',
    'tuna',
    'blair',
    'holi',
    'parrot',
    'khaje',
    'bengal',
  };

  static const _tensorPlatforms = {
    'gs101',
    'gs201',
    'zuma',
    'zumapro',
    'husky',
    'shiba',
    'akita',
    'cheetah',
    'panther',
    'tangorpro',
    'felix',
    'tokay',
    'caiman',
    'komodo',
    'comet',
    'mustang',
    'stallion',
    'frankel',
  };

  /// Snapdragon SM model number → Hexagon HTP generation (QAIRT `Vxx`).
  static const _hexagonBySm = {
    '8350': 'v68',
    '7325': 'v68',
    '8450': 'v69',
    '8475': 'v69',
    '7450': 'v69',
    '6450': 'v69',
    '8550': 'v73',
    '7475': 'v73',
    '8650': 'v75',
    '8635': 'v75',
    '7550': 'v75',
    '7675': 'v75',
    '7635': 'v75',
    '8750': 'v79',
    '8735': 'v79',
    '7750': 'v79',
    '8850': 'v81',
    '8845': 'v81',
  };

  static const _hexagonByPlatform = {
    'lahaina': 'v68',
    'taro': 'v69',
    'kalama': 'v73',
    'pineapple': 'v75',
    'volcano': 'v75',
    'tuna': 'v75',
    'sun': 'v79',
    'crow': 'v81',
  };

  /// SoC vendor inferred from `ro.soc.manufacturer` / `ro.soc.model` and
  /// board properties, with vendor product codenames as a fallback.
  LocalNpuVendor get npuVendor {
    final sm = _norm(socManufacturer);
    final soc = _norm(socModel);
    final platform = _norm(boardPlatform);
    final hw = _norm(hardware);
    final brd = _norm(board);
    if (sm.contains('qualcomm') ||
        sm.contains('qcom') ||
        _qualcommModel.hasMatch(soc) ||
        _qualcommModel.hasMatch(platform) ||
        _qualcommModel.hasMatch(hw) ||
        _qualcommPlatforms.contains(platform) ||
        _qualcommPlatforms.contains(hw) ||
        _qualcommPlatforms.contains(brd)) {
      return LocalNpuVendor.qualcomm;
    }
    if (sm.contains('mediatek') ||
        sm.contains('mtk') ||
        _mediatekModel.hasMatch(soc) ||
        _mediatekModel.hasMatch(platform) ||
        _mediatekModel.hasMatch(hw)) {
      return LocalNpuVendor.mediaTek;
    }
    if (sm.contains('google') ||
        soc.contains('tensor') ||
        _tensorPlatforms.contains(platform) ||
        _tensorPlatforms.contains(hw) ||
        _tensorPlatforms.contains(brd)) {
      return LocalNpuVendor.googleTensor;
    }
    if (sm.contains('samsung') ||
        soc.contains('exynos') ||
        platform.contains('exynos') ||
        hw.contains('exynos') ||
        _exynosModel.hasMatch(soc)) {
      return LocalNpuVendor.samsung;
    }
    return LocalNpuVendor.unknown;
  }

  /// Friendly chip label such as 「高通骁龙 SM8650」 or 「Google Tensor G4」.
  String get chipLabel {
    final vendor = npuVendor;
    final id = socModel ?? boardPlatform ?? hardware ?? model;
    if (id == null) {
      return vendor == LocalNpuVendor.unknown ? '当前手机' : vendor.chipPrefix;
    }
    final prefix = vendor.chipPrefix;
    if (prefix.isEmpty) return id;
    final lowerId = id.toLowerCase();
    if (lowerId.contains(prefix.toLowerCase())) return id;
    if (vendor == LocalNpuVendor.googleTensor && lowerId.contains('tensor')) {
      return id;
    }
    return '$prefix $id';
  }

  /// Hexagon HTP generation (e.g. `v75`) for Qualcomm devices, or null when
  /// the SoC is unknown or too old to match a published QNN runtime.
  String? get hexagonVersion {
    if (npuVendor != LocalNpuVendor.qualcomm) return null;
    final soc = _norm(socModel);
    final platform = _norm(boardPlatform);
    final match =
        RegExp(r'sm(\d{4})').firstMatch(soc) ??
        RegExp(r'sm(\d{4})').firstMatch(platform) ??
        RegExp(r'sm(\d{4})').firstMatch(_norm(hardware));
    if (match != null) return _hexagonBySm[match.group(1)];
    for (final key in [platform, _norm(hardware), _norm(board)]) {
      final version = _hexagonByPlatform[key];
      if (version != null) return version;
    }
    return null;
  }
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

  String get tagline => switch (this) {
    LocalModelTier.standard => '拍照识餐、一句话记录、菜名估算都能用',
    LocalModelTier.vision => '中餐照片识别更准，同样支持拍照与文字记录',
    LocalModelTier.lite => '体积小、省内存，只支持文字记录单个食物',
    LocalModelTier.custom => '中餐文字描述更准，不支持拍照',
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

/// One `.so` entry inside an official NPU runtime archive.
class LocalNpuLibraryEntry {
  const LocalNpuLibraryEntry({
    required this.archivePath,
    required this.fileName,
    required this.sizeBytes,
    this.hexagon,
  });

  /// Path inside the downloaded AAR/zip archive.
  final String archivePath;

  /// Basename written into the app-private NPU dispatch directory.
  final String fileName;

  final int sizeBytes;

  /// Hexagon HTP generation (`v68` … `v85`) for Qualcomm stub/skel pairs;
  /// null for vendor-independent libraries.
  final String? hexagon;
}

/// An official runtime archive (AAR) and the libraries extracted from it.
class LocalNpuArchive {
  const LocalNpuArchive({required this.file, required this.entries});

  final LocalModelFileSpec file;
  final List<LocalNpuLibraryEntry> entries;
}

/// Official NPU runtime delivered on demand for one SoC vendor.
///
/// The app downloads the vendor's official LiteRT NPU runtime (and Qualcomm's
/// QNN runtime from Maven Central) into app-private storage instead of
/// bundling hundreds of megabytes of vendor libraries in the APK.
class LocalNpuRuntimeSpec {
  const LocalNpuRuntimeSpec({
    required this.vendor,
    required this.displayName,
    required this.description,
    required this.archives,
    this.minSdk,
    this.minSdkLabel,
    this.excludedBuildPrefix,
    this.storageHint,
  });

  final LocalNpuVendor vendor;
  final String displayName;
  final String description;
  final List<LocalNpuArchive> archives;
  final int? minSdk;
  final String? minSdkLabel;
  final String? excludedBuildPrefix;
  final String? storageHint;

  int get totalDownloadBytes =>
      archives.fold(0, (sum, archive) => sum + archive.file.sizeBytes);

  /// Friendly reason this runtime cannot run on [info], or null when supported.
  String? unsupportedReason(LocalDeviceInfo? info) {
    if (info == null) return null;
    final sdk = info.sdkInt;
    final minimum = minSdk;
    if (minimum != null && sdk != null && sdk < minimum) {
      final label = minSdkLabel ?? 'API $minimum';
      return '当前系统版本暂不支持 ${vendor.label} NPU（需 $label 及以上），将自动使用 GPU 加速';
    }
    final prefix = excludedBuildPrefix;
    if (prefix != null && (info.buildId?.startsWith(prefix) ?? false)) {
      return '当前系统版本暂不支持 ${vendor.label} NPU，将自动使用 GPU 加速';
    }
    return null;
  }

  /// Libraries needed on a device with [hexagon] (all entries when unknown).
  List<LocalNpuLibraryEntry> entriesForHexagon(String? hexagon) => [
    for (final archive in archives)
      for (final entry in archive.entries)
        if (entry.hexagon == null ||
            hexagon == null ||
            entry.hexagon == hexagon)
          entry,
  ];

  /// Bytes occupied in app storage after extracting [hexagon]'s libraries.
  int storageBytesForHexagon(String? hexagon) =>
      entriesForHexagon(hexagon).fold(0, (sum, entry) => sum + entry.sizeBytes);
}

/// Pinned model files. The standard and lite tiers track `unsloth` GGUF
/// repositories; the vision tier is QingKa's route-3 full-modality vision-LoRA
/// merged GGUF pair (282 modules across the vision and language towers plus a
/// refreshed vision-tower mmproj) and the custom tier is QingKa's fine-tuned
/// LiteRT-LM GPU bundle. Digests are verified by the downloader so a mirror
/// cannot substitute different weights.
class LocalModelCatalog {
  const LocalModelCatalog._();

  static const _standardRepo = 'unsloth/Qwen3.5-2B-GGUF';
  static const _standardRevision = 'f6d5376be1edb4d416d56da11e5397a961aca8ae';
  static const _visionRepo = 'yousa0624/qingka-food-vision-2b-gguf';
  static const _visionRevision = '1f399f704d8cfc70de1d319bb4b7f205d7995fe9';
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

  /// Route-3 full-modality vision LoRA (282 modules: 96 vision-tower + 186
  /// language) merged into the base weights, paired with a refreshed
  /// vision-tower mmproj.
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
        sizeBytes: 1322982240,
        sha256:
            '0c170e6c7db21b837d8d9f6f080cdd9671a510e8358d280e45ef7dd813119690',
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
        sizeBytes: 668227040,
        sha256:
            '22aae29be8506899939121faaa7890778079d93c0e59d8897bd6e1f8778d8561',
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

  static const _mavenCentral = 'https://repo1.maven.org/maven2';
  static const _mavenMirror = 'https://maven.aliyun.com/repository/public';
  static const _googleMaven = 'https://dl.google.com/dl/android/maven2';
  static const _googleMavenMirror =
      'https://maven.aliyun.com/repository/google';
  static const _litertGroup = 'jni/arm64-v8a';

  /// Official LiteRT NPU runtime for Qualcomm Snapdragon (LiteRT 2.4.1 +
  /// QNN/QAIRT 2.52.0 from Maven Central). The LiteRT AAR only ships the
  /// dispatcher and compiler plugin; Qualcomm's QNN host and Hexagon skeleton
  /// libraries are downloaded from `com.qualcomm.qti:qnn-runtime` and only the
  /// matching Hexagon generation is extracted.
  static const LocalNpuRuntimeSpec npuQualcomm = LocalNpuRuntimeSpec(
    vendor: LocalNpuVendor.qualcomm,
    displayName: '高通骁龙 NPU 运行库',
    description: '官方 LiteRT Qualcomm 运行库 + QNN 运行时，仅解压当前芯片对应的 Hexagon 版本。',
    storageHint: '约 120 MB 存储空间',
    archives: [
      LocalNpuArchive(
        file: LocalModelFileSpec(
          fileName: 'litert-npu-runtime-qualcomm-2.4.1.aar',
          url:
              '$_googleMaven/com/google/ai/edge/litert/'
              'litert-npu-runtime-qualcomm/2.4.1/'
              'litert-npu-runtime-qualcomm-2.4.1.aar',
          mirrorUrl:
              '$_googleMavenMirror/com/google/ai/edge/litert/'
              'litert-npu-runtime-qualcomm/2.4.1/'
              'litert-npu-runtime-qualcomm-2.4.1.aar',
          sizeBytes: 596163,
          sha256: 'bcdb085afef54baea3624fa6effc98c0535a06aad97e969f7e87b25303e8599d',
        ),
        entries: [
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libLiteRtCompilerPlugin_Qualcomm.so',
            fileName: 'libLiteRtCompilerPlugin_Qualcomm.so',
            sizeBytes: 953512,
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libLiteRtDispatch_Qualcomm.so',
            fileName: 'libLiteRtDispatch_Qualcomm.so',
            sizeBytes: 461880,
          ),
        ],
      ),
      LocalNpuArchive(
        file: LocalModelFileSpec(
          fileName: 'qnn-runtime-2.52.0.aar',
          url:
              '$_mavenCentral/com/qualcomm/qti/qnn-runtime/2.52.0/'
              'qnn-runtime-2.52.0.aar',
          mirrorUrl:
              '$_mavenMirror/com/qualcomm/qti/qnn-runtime/2.52.0/'
              'qnn-runtime-2.52.0.aar',
          sizeBytes: 82248067,
          sha256: '02fb79bc70368e86a27c4d26f54cb030f51575f18ee1cc9bd5f2fdf195b30f6c',
        ),
        entries: [
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnSystem.so',
            fileName: 'libQnnSystem.so',
            sizeBytes: 4225816,
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtp.so',
            fileName: 'libQnnHtp.so',
            sizeBytes: 4902376,
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpPrepare.so',
            fileName: 'libQnnHtpPrepare.so',
            sizeBytes: 89613160,
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV68Stub.so',
            fileName: 'libQnnHtpV68Stub.so',
            sizeBytes: 806528,
            hexagon: 'v68',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV68Skel.so',
            fileName: 'libQnnHtpV68Skel.so',
            sizeBytes: 13544124,
            hexagon: 'v68',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV69Stub.so',
            fileName: 'libQnnHtpV69Stub.so',
            sizeBytes: 806528,
            hexagon: 'v69',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV69Skel.so',
            fileName: 'libQnnHtpV69Skel.so',
            sizeBytes: 13587900,
            hexagon: 'v69',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV73Stub.so',
            fileName: 'libQnnHtpV73Stub.so',
            sizeBytes: 814008,
            hexagon: 'v73',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV73Skel.so',
            fileName: 'libQnnHtpV73Skel.so',
            sizeBytes: 20284360,
            hexagon: 'v73',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV75Stub.so',
            fileName: 'libQnnHtpV75Stub.so',
            sizeBytes: 814008,
            hexagon: 'v75',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV75Skel.so',
            fileName: 'libQnnHtpV75Skel.so',
            sizeBytes: 20263852,
            hexagon: 'v75',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV79Stub.so',
            fileName: 'libQnnHtpV79Stub.so',
            sizeBytes: 814008,
            hexagon: 'v79',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV79Skel.so',
            fileName: 'libQnnHtpV79Skel.so',
            sizeBytes: 20085304,
            hexagon: 'v79',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV81Stub.so',
            fileName: 'libQnnHtpV81Stub.so',
            sizeBytes: 838632,
            hexagon: 'v81',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV81Skel.so',
            fileName: 'libQnnHtpV81Skel.so',
            sizeBytes: 21284460,
            hexagon: 'v81',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV85Stub.so',
            fileName: 'libQnnHtpV85Stub.so',
            sizeBytes: 887528,
            hexagon: 'v85',
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libQnnHtpV85Skel.so',
            fileName: 'libQnnHtpV85Skel.so',
            sizeBytes: 21140768,
            hexagon: 'v85',
          ),
        ],
      ),
    ],
  );

  /// Official LiteRT NPU runtime for MediaTek Dimensity (dispatcher + JIT
  /// compiler plugin; MediaTek's NeuroPilot libraries are system-provided).
  static const LocalNpuRuntimeSpec npuMediaTek = LocalNpuRuntimeSpec(
    vendor: LocalNpuVendor.mediaTek,
    displayName: '联发科天玑 NPU 运行库',
    description: '官方 LiteRT MediaTek 运行库，自动使用系统自带的 NeuroPilot 组件。',
    storageHint: '约 0.5 MB 存储空间',
    archives: [
      LocalNpuArchive(
        file: LocalModelFileSpec(
          fileName: 'litert-npu-runtime-mediatek-2.4.1.aar',
          url:
              '$_googleMaven/com/google/ai/edge/litert/'
              'litert-npu-runtime-mediatek/2.4.1/'
              'litert-npu-runtime-mediatek-2.4.1.aar',
          mirrorUrl:
              '$_googleMavenMirror/com/google/ai/edge/litert/'
              'litert-npu-runtime-mediatek/2.4.1/'
              'litert-npu-runtime-mediatek-2.4.1.aar',
          sizeBytes: 232942,
          sha256: '9a9b1214b1cb5852a6f5cc9b019921eae3624af6715c289e01dc1fce12d674c3',
        ),
        entries: [
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libLiteRtCompilerPlugin_MediaTek.so',
            fileName: 'libLiteRtCompilerPlugin_MediaTek.so',
            sizeBytes: 297944,
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libLiteRtDispatch_MediaTek.so',
            fileName: 'libLiteRtDispatch_MediaTek.so',
            sizeBytes: 183200,
          ),
        ],
      ),
    ],
  );

  /// Official LiteRT NPU runtime for Google Tensor (requires Android 16+,
  /// excluding BP2A builds; Tensor firmware provides the EdgeTPU libraries).
  static const LocalNpuRuntimeSpec npuGoogleTensor = LocalNpuRuntimeSpec(
    vendor: LocalNpuVendor.googleTensor,
    displayName: 'Google Tensor NPU 运行库',
    description: '官方 LiteRT Google Tensor 运行库，使用系统自带的 EdgeTPU 固件库。',
    minSdk: 36,
    minSdkLabel: 'Android 16',
    excludedBuildPrefix: 'BP2A',
    storageHint: '约 1.5 MB 存储空间',
    archives: [
      LocalNpuArchive(
        file: LocalModelFileSpec(
          fileName: 'litert-npu-runtime-google-tensor-2.4.1.aar',
          url:
              '$_googleMaven/com/google/ai/edge/litert/'
              'litert-npu-runtime-google-tensor/2.4.1/'
              'litert-npu-runtime-google-tensor-2.4.1.aar',
          mirrorUrl:
              '$_googleMavenMirror/com/google/ai/edge/litert/'
              'litert-npu-runtime-google-tensor/2.4.1/'
              'litert-npu-runtime-google-tensor-2.4.1.aar',
          sizeBytes: 689114,
          sha256: '944aadafc6b362aa7fbb5467528d3d579c641e35cb056b5bbace854e816370a7',
        ),
        entries: [
          LocalNpuLibraryEntry(
            archivePath:
                '$_litertGroup/libLiteRtCompilerPlugin_google_tensor.so',
            fileName: 'libLiteRtCompilerPlugin_google_tensor.so',
            sizeBytes: 955368,
          ),
          LocalNpuLibraryEntry(
            archivePath: '$_litertGroup/libLiteRtDispatch_GoogleTensor.so',
            fileName: 'libLiteRtDispatch_GoogleTensor.so',
            sizeBytes: 594728,
          ),
        ],
      ),
    ],
  );

  static const List<LocalNpuRuntimeSpec> npuRuntimeSpecs = [
    npuQualcomm,
    npuMediaTek,
    npuGoogleTensor,
  ];

  /// Official on-demand NPU runtime for [vendor], or null when the vendor has
  /// no public runtime (e.g. Samsung) and should silently use GPU.
  static LocalNpuRuntimeSpec? npuRuntimeForVendor(LocalNpuVendor? vendor) =>
      switch (vendor) {
        LocalNpuVendor.qualcomm => npuQualcomm,
        LocalNpuVendor.mediaTek => npuMediaTek,
        LocalNpuVendor.googleTensor => npuGoogleTensor,
        _ => null,
      };

  static LocalNpuRuntimeSpec? npuRuntimeForDevice(LocalDeviceInfo? info) =>
      info == null ? null : npuRuntimeForVendor(info.npuVendor);

  /// Matches an installed dispatch directory back to its runtime spec.
  static LocalNpuRuntimeSpec? npuRuntimeForDispatch(
    LocalNpuDispatch? dispatch,
  ) {
    if (dispatch == null) return null;
    for (final spec in npuRuntimeSpecs) {
      final names = {
        for (final archive in spec.archives)
          for (final entry in archive.entries) entry.fileName,
      };
      if (dispatch.fileNames.any(names.contains)) return spec;
    }
    return null;
  }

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
    description: '让「2B 主力档」的一句话记录和菜名估算更贴合中餐；下载后自动启用。',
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

  static const _visionTextLoraFileName =
      'QingKa-Food-Vision-Text-LoRA-F16.gguf';
  static const _visionTextLoraRevision =
      'ca9d7f887c9007261624473cc5a3523b730c81d4';

  /// Language layers extracted from the vision fine-tune LoRA
  /// (`tools/food_lora/export_vision_text_lora.py`) and converted to a GGUF
  /// LoRA. It stacks on the original 2B tier without re-downloading 2 GB of
  /// weights, giving a lightweight way to get the vision fine-tune's Chinese
  /// food improvements.
  static final LocalLoraPreset visionTextLora = LocalLoraPreset(
    id: 'qingka-vision-text-2b',
    displayName: '轻卡中餐视觉增强 LoRA',
    description:
        '从视觉微调 LoRA 提取语言层，让原版「2B 主力档」的中餐菜名与营养描述更准；'
        '无需重新下载 2B 模型，约 33 MB，下载后自动启用。',
    file: LocalModelFileSpec(
      fileName: _visionTextLoraFileName,
      url: _hfUrl(
        _textLoraRepo,
        _visionTextLoraRevision,
        _visionTextLoraFileName,
      ),
      mirrorUrl: _mirrorUrl(
        _textLoraRepo,
        _visionTextLoraRevision,
        _visionTextLoraFileName,
      ),
      sizeBytes: 33664224,
      sha256:
          '8281ca25075ecacb2e944b4ade38f041c666215e20c8496af3239012dd2b86cb',
    ),
  );

  static const _dbAlignedLoraFileName = 'QingKa-Food-DB-Aligned-LoRA-F16.gguf';
  static const _dbAlignedLoraRevision =
      '65b81bd35458c804f005cc7406404ee43439fd35';

  /// Vision + text LoRA trained directly on local food-library names
  /// (DB-aligned, language-only LoRA over 186 language modules). Preferred
  /// default over [visionTextLora]; both stack on the 2B GGUF tier.
  static final LocalLoraPreset dbAlignedLora = LocalLoraPreset(
    id: 'qingka-db-aligned-lora-2b',
    displayName: '轻卡食物库对齐视觉+文本 LoRA',
    description:
        '对齐本地食物库菜名的视觉+文本混合微调（仅语言层外置），'
        '让原版「2B 主力档」拍照菜名更容易命中食物库、文本记录 JSON 更稳定；'
        '约 33 MB，下载后自动启用。',
    file: LocalModelFileSpec(
      fileName: _dbAlignedLoraFileName,
      url: _hfUrl(
        _textLoraRepo,
        _dbAlignedLoraRevision,
        _dbAlignedLoraFileName,
      ),
      mirrorUrl: _mirrorUrl(
        _textLoraRepo,
        _dbAlignedLoraRevision,
        _dbAlignedLoraFileName,
      ),
      sizeBytes: 33664224,
      sha256:
          '5a60fc0097c7a9a251a9ce0cc76ad9114ecf1a0d9ce4118b36f4bace04281aa2',
    ),
  );

  static List<LocalLoraPreset> get loraPresets => [
    dbAlignedLora,
    visionTextLora,
    textLora,
  ];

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
    this.deviceInfo,
    this.npuDownloading = false,
    this.npuDownloadProgress = 0,
    this.npuDownloadReceivedBytes = 0,
    this.npuDownloadTotalBytes = 0,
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

  /// Detected phone SoC facts used for one-tap NPU adaptation.
  final LocalDeviceInfo? deviceInfo;

  /// True while the official NPU runtime is being downloaded and extracted.
  final bool npuDownloading;
  final double npuDownloadProgress;
  final int npuDownloadReceivedBytes;
  final int npuDownloadTotalBytes;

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
      downloadingTier != null || downloadingLoraId != null || npuDownloading;

  bool get isDownloadingLora => downloadingLoraId != null;

  bool get isDownloadingNpu => npuDownloading;

  /// Official on-demand NPU runtime matching the detected phone chip.
  LocalNpuRuntimeSpec? get npuRuntimeSpec =>
      LocalModelCatalog.npuRuntimeForDevice(deviceInfo);

  /// Runtime spec that owns the currently installed NPU libraries, if any.
  LocalNpuRuntimeSpec? get installedNpuSpec =>
      LocalModelCatalog.npuRuntimeForDispatch(npuDispatch);

  double get npuDownloadFraction => npuDownloadProgress.clamp(0.0, 1.0);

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
    Object? deviceInfo = _sentinel,
    bool? npuDownloading,
    double? npuDownloadProgress,
    int? npuDownloadReceivedBytes,
    int? npuDownloadTotalBytes,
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
      deviceInfo: identical(deviceInfo, _sentinel)
          ? this.deviceInfo
          : deviceInfo as LocalDeviceInfo?,
      npuDownloading: npuDownloading ?? this.npuDownloading,
      npuDownloadProgress: npuDownloadProgress ?? this.npuDownloadProgress,
      npuDownloadReceivedBytes:
          npuDownloadReceivedBytes ?? this.npuDownloadReceivedBytes,
      npuDownloadTotalBytes:
          npuDownloadTotalBytes ?? this.npuDownloadTotalBytes,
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
