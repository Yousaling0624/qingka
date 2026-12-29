import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:llamadart/llamadart.dart'
    show
        LiteRtLmNpuDispatchStatus,
        LiteRtLmNpuVendor,
        ModelDownloadCancelToken,
        probeLiteRtLmNpuDispatch;

import '../db/app_database.dart';
import '../models/local_model.dart';
import '../models/recognition_progress.dart';
import '../models/models.dart';
import 'local_model_runtime.dart';
import 'local_model_store.dart';

/// Human-readable reason the lite tier rejects a request.
const liteVisionUnsupportedMessage =
    '极速档 0.8B 仅支持单个食物的文字识别，不支持拍照或营养表 OCR；请切换到 2B 主力档，或使用可用的云端 API 识别';

const liteMultiItemMessage = '极速档一次只识别一个食物，请拆成多次记录，或切换到 2B 主力档';
const textOnlyVisionUnsupportedMessage =
    '当前档位不支持拍照或营养表 OCR，请切换到「2B 主力档」或使用云端 API 识别';

/// A picked local file handed to [LocalModelService.importLora].
///
/// Keeping this abstract lets the UI pass a `file_picker` `PlatformFile`
/// stream, while tests feed in-memory bytes without platform channels.
class LocalLoraImport {
  const LocalLoraImport({
    required this.name,
    required this.openRead,
    this.sizeBytes,
  });

  final String name;
  final int? sizeBytes;
  final Stream<List<int>> Function() openRead;
}

/// A picked vendor NPU runtime library handed to
/// [LocalModelService.importNpuLibrary].
class LocalNpuLibraryImport {
  const LocalNpuLibraryImport({
    required this.name,
    required this.openRead,
    this.sizeBytes,
  });

  final String name;
  final int? sizeBytes;
  final Stream<List<int>> Function() openRead;
}

/// Result of probing whether a vendor NPU runtime is usable on this device.
class LocalNpuProbeResult {
  const LocalNpuProbeResult({
    required this.available,
    this.vendor,
    this.reason,
  });

  final bool available;
  final String? vendor;

  /// Friendly reason the NPU is unavailable, or null when available.
  final String? reason;
}

typedef LocalNpuProbe = Future<LocalNpuProbeResult> Function(String? dir);

/// Reads device/SoC facts used to pick the matching official NPU runtime.
typedef LocalDeviceInfoProbe = Future<LocalDeviceInfo?> Function();

const _platformChannel = MethodChannel('qingka/platform');

Future<LocalDeviceInfo?> _defaultDeviceInfoProbe() async {
  if (kIsWeb || !Platform.isAndroid) return null;
  try {
    final result = await _platformChannel.invokeMethod<Map<Object?, Object?>>(
      'deviceInfo',
    );
    if (result == null) return null;
    return LocalDeviceInfo.fromMap(result);
  } catch (_) {
    return null;
  }
}

Future<LocalNpuProbeResult> _defaultNpuProbe(String? dispatchLibDir) async {
  if (kIsWeb || !Platform.isAndroid) {
    return const LocalNpuProbeResult(
      available: false,
      reason: 'NPU 推理仅支持 Android arm64 设备',
    );
  }
  if (Abi.current() != Abi.androidArm64) {
    return const LocalNpuProbeResult(
      available: false,
      reason: '当前设备不是 arm64 架构，无法使用 NPU 推理',
    );
  }
  try {
    final report = await probeLiteRtLmNpuDispatch(
      dispatchLibDir: dispatchLibDir,
    );
    final vendor = _npuVendorLabel(report.vendor);
    if (report.isAvailable) {
      return LocalNpuProbeResult(available: true, vendor: vendor);
    }
    return LocalNpuProbeResult(
      available: false,
      vendor: vendor,
      reason: _describeNpuProbeFailure(report.status),
    );
  } catch (_) {
    return const LocalNpuProbeResult(
      available: false,
      reason: 'NPU 运行库探测失败，将回退 GPU / CPU',
    );
  }
}

String? _npuVendorLabel(LiteRtLmNpuVendor? vendor) => switch (vendor) {
  LiteRtLmNpuVendor.googleTensor => 'Google Tensor',
  LiteRtLmNpuVendor.qualcomm => 'Qualcomm',
  LiteRtLmNpuVendor.mediaTek => 'MediaTek',
  LiteRtLmNpuVendor.samsung => 'Samsung',
  LiteRtLmNpuVendor.unknown => '未知厂商',
  null => null,
};

String _describeNpuProbeFailure(LiteRtLmNpuDispatchStatus status) =>
    switch (status) {
      LiteRtLmNpuDispatchStatus.available => 'NPU 运行库可用',
      LiteRtLmNpuDispatchStatus.extractionDisabled =>
        'APK 未解压原生库，LiteRT-LM 无法加载 NPU 运行库',
      LiteRtLmNpuDispatchStatus.missingDispatcher =>
        '未找到厂商 NPU 运行库（libLiteRtDispatch_*.so），请导入对应手机 SoC 的运行库',
      LiteRtLmNpuDispatchStatus.multipleDispatchers =>
        '找到多个厂商 NPU 运行库，请只保留当前手机厂商的一个',
      LiteRtLmNpuDispatchStatus.runtimeUnsupported => '当前 LiteRT-LM 运行时不支持 NPU',
      LiteRtLmNpuDispatchStatus.unsupportedPlatform =>
        'NPU 推理仅支持 Android arm64 设备',
      LiteRtLmNpuDispatchStatus.unresolvableDirectory =>
        '无法定位 NPU 运行库目录，请导入对应手机厂商的运行库',
      LiteRtLmNpuDispatchStatus.unsupportedTensorFirmware =>
        '当前系统版本不满足 Google Tensor NPU 要求（需 Android 16 及以上）',
    };

final _liteItemSeparator = RegExp(r'[、，,；;]|还有|以及|外加|另外|再加|和|跟|与|配');
final _liteMultiQuantity = RegExp(
  r'([一二两三四五六七八九十半几\d]+)\s*'
  r'(个|碗|杯|份|片|根|块|只|袋|盒|瓶|勺|串|盘|碟|条|颗|粒|枚|听|罐|克|千克|g|kg|ml|毫升)'
  r'[^，。,.；;]*'
  r'([一二两三四五六七八九十半几\d]+)\s*'
  r'(个|碗|杯|份|片|根|块|只|袋|盒|瓶|勺|串|盘|碟|条|颗|粒|枚|听|罐|克|千克|g|kg|ml|毫升)',
);

/// Returns a reason when [message] is outside the 0.8B lite tier's scope.
///
/// The lite tier is deliberately limited to one short food phrase with no
/// follow-up edits. Rejecting before inference keeps the promise of fast,
/// low-memory behavior and avoids tiny models mangling multi-item requests.
String? liteDescribeIssue(String message, List<AiFoodItem> draft) {
  if (draft.isNotEmpty) {
    return '极速档不支持多轮修改，请先点「重来」只记录一个食物，或切换到 2B 主力档';
  }
  final text = message.trim();
  if (text.length > 24) {
    return '极速档只支持简短的单品描述，请拆成多次记录，或切换到 2B 主力档';
  }
  final normalized = text.replaceAll('和牛', '');
  if (_liteItemSeparator.hasMatch(normalized) ||
      _liteMultiQuantity.hasMatch(normalized)) {
    return liteMultiItemMessage;
  }
  return null;
}

/// Whether the current device/ABI has a bundled llama.cpp runtime.
class LocalModelPlatformSupport {
  const LocalModelPlatformSupport({required this.supported, this.reason});

  final bool supported;
  final String? reason;

  factory LocalModelPlatformSupport.current() {
    if (kIsWeb) {
      return const LocalModelPlatformSupport(
        supported: false,
        reason: '网页端不支持本地模型推理',
      );
    }
    if (Platform.isAndroid) {
      final abi = Abi.current();
      if (abi == Abi.androidArm64 || abi == Abi.androidX64) {
        return const LocalModelPlatformSupport(supported: true);
      }
      return const LocalModelPlatformSupport(
        supported: false,
        reason: '当前设备为 32 位架构，暂不支持本地模型推理；可配置 API Key 使用云端识别',
      );
    }
    // Desktop and iOS targets are supported for development and future
    // platforms; the shipping app currently targets Android.
    return const LocalModelPlatformSupport(supported: true);
  }
}

/// Owns the local model catalog state: download, install detection, lazy
/// loading and serialized inference.
///
/// Only one model is loaded at a time to bound memory. Recognition calls are
/// queued on [_queue] because llama.cpp contexts cannot generate concurrently.
class LocalModelService extends ChangeNotifier {
  LocalModelService({
    required this._getDb,
    LocalModelRuntime? runtime,
    LocalModelStore? store,
    LocalModelPlatformSupport? platform,
    LocalNpuProbe? npuProbe,
    LocalDeviceInfoProbe? deviceInfoProbe,
  }) : _runtime = runtime ?? LlamaLocalRuntime(),
       _store = store ?? LlamadartModelStore(),
       _platform = platform ?? LocalModelPlatformSupport.current(),
       _npuProbe = npuProbe ?? _defaultNpuProbe,
       _deviceInfoProbe = deviceInfoProbe ?? _defaultDeviceInfoProbe;

  final AppDatabase Function() _getDb;
  final LocalModelRuntime _runtime;
  final LocalModelStore _store;
  final LocalModelPlatformSupport _platform;
  final LocalNpuProbe _npuProbe;
  final LocalDeviceInfoProbe _deviceInfoProbe;

  LocalModelState _state = const LocalModelState();
  Future<void>? _initFuture;
  ModelDownloadCancelToken? _downloadToken;
  ModelDownloadCancelToken? _loraDownloadToken;
  ModelDownloadCancelToken? _npuDownloadToken;
  Future<void> _queue = Future<void>.value();
  bool _disposed = false;
  int _resetGeneration = 0;

  LocalModelState get state => _state;

  String _downloadBusyMessage(String action) {
    if (_state.downloadingTier != null) {
      return '模型下载中，请等待完成或取消后再$action';
    }
    if (_state.isDownloadingLora) {
      return 'LoRA 下载中，请等待完成或取消后再$action';
    }
    return 'NPU 运行库下载中，请等待完成或取消后再$action';
  }

  LocalModelTier get selectedTier => _state.selectedTier;

  bool get isReady => _state.isReady;

  Future<void> initialize() => _initFuture ??= _initialize();

  Future<void> _initialize() async {
    final generation = _resetGeneration;
    var selected = LocalModelTier.standard;
    var source = LocalModelDownloadSource.domestic;
    var accelerator = LocalModelAccelerator.auto;
    var performanceMode = LocalModelPerformanceMode.balanced;
    var loraEnabled = true;
    var loraScale = LocalModelCatalog.loraDefaultScale;
    try {
      final raw = await _getDb().getSetting(SettingsKeys.localModelTier);
      selected = LocalModelTier.values.firstWhere(
        (tier) => tier.name == raw,
        orElse: () => LocalModelTier.standard,
      );
    } catch (_) {
      // Reading the preference is best-effort; default to the 2B tier.
    }
    try {
      final raw = await _getDb().getSetting(SettingsKeys.localModelSource);
      source = LocalModelDownloadSource.values.firstWhere(
        (item) => item.name == raw,
        orElse: () => LocalModelDownloadSource.domestic,
      );
    } catch (_) {
      // Default to the domestic mirror when the preference cannot be read.
    }
    try {
      final raw = await _getDb().getSetting(SettingsKeys.localModelAccelerator);
      accelerator = LocalModelAccelerator.values.firstWhere(
        (item) => item.name == raw,
        orElse: () => LocalModelAccelerator.auto,
      );
    } catch (_) {
      // GPU-first stays the default when the preference cannot be read.
    }
    try {
      final raw = await _getDb().getSetting(SettingsKeys.localModelPerformance);
      performanceMode = LocalModelPerformanceMode.values.firstWhere(
        (item) => item.name == raw,
        orElse: () => LocalModelPerformanceMode.balanced,
      );
    } catch (_) {
      // Balanced stays the default when the preference cannot be read.
    }
    try {
      final raw = await _getDb().getSetting(SettingsKeys.localModelLoraEnabled);
      if (raw == 'false') loraEnabled = false;
    } catch (_) {
      // Enabled stays the default when the preference cannot be read.
    }
    try {
      final raw = await _getDb().getSetting(SettingsKeys.localModelLoraScale);
      final parsed = double.tryParse(raw ?? '');
      if (parsed != null && parsed.isFinite) {
        loraScale = _clampLoraScale(parsed);
      }
    } catch (_) {
      // Default strength applies when the preference cannot be read.
    }

    final support = _platform;
    final installed = <LocalModelTier>{};
    LocalLoraAdapter? loraAdapter;
    LocalNpuDispatch? npuDispatch;
    if (support.supported) {
      for (final tier in LocalModelTier.values) {
        try {
          if (await _store.locate(LocalModelCatalog.of(tier)) != null) {
            installed.add(tier);
          }
        } catch (_) {
          // A missing directory or plugin is treated as "not downloaded".
        }
      }
      try {
        loraAdapter = await _store.locateLora();
      } catch (_) {
        // An unreadable adapter directory is treated as "not imported".
      }
      try {
        npuDispatch = await _store.locateNpuDispatch();
      } catch (_) {
        // An unreadable NPU directory is treated as "not imported".
      }
    }
    final probe = await _runNpuProbe(npuDispatch);
    final deviceInfo = await _runDeviceInfoProbe();
    if (_disposed || generation != _resetGeneration) return;
    _update(
      _state.copyWith(
        initialized: true,
        supported: support.supported,
        unsupportedReason: support.reason,
        selectedTier: selected,
        installedTiers: installed,
        downloadSource: source,
        accelerator: accelerator,
        performanceMode: performanceMode,
        npuDispatch: npuDispatch,
        npuAvailable: probe.available,
        npuVendor: probe.vendor,
        npuProbeMessage: probe.reason,
        deviceInfo: deviceInfo,
        loraAdapter: loraAdapter,
        loraEnabled: loraEnabled,
        loraScale: loraScale,
      ),
    );
  }

  Future<LocalDeviceInfo?> _runDeviceInfoProbe() async {
    if (!_platform.supported) return null;
    try {
      return await _deviceInfoProbe();
    } catch (_) {
      return null;
    }
  }

  Future<LocalNpuProbeResult> _runNpuProbe(LocalNpuDispatch? dispatch) async {
    if (!_platform.supported) {
      return LocalNpuProbeResult(
        available: false,
        reason: _platform.reason ?? '当前设备不支持本地模型',
      );
    }
    try {
      return await _npuProbe(dispatch?.directoryPath);
    } catch (_) {
      return const LocalNpuProbeResult(
        available: false,
        reason: 'NPU 运行库探测失败，将回退 GPU / CPU',
      );
    }
  }

  /// Imports (or replaces) the custom GGUF LoRA adapter. A successful import
  /// enables it and releases the loaded model so the next request reloads
  /// with the adapter applied.
  Future<void> importLora(LocalLoraImport source) async {
    await initialize();
    if (!_state.supported) {
      throw LocalModelException(_state.unsupportedReason ?? '当前设备不支持本地模型');
    }
    if (_state.isDownloading) {
      throw LocalModelException(_downloadBusyMessage('导入 LoRA 适配器'));
    }
    if (!source.name.toLowerCase().endsWith('.gguf')) {
      throw LocalModelException(
        '请选择 .gguf 格式的 GGUF LoRA 适配器；'
        'PEFT safetensors 需先用 llama.cpp 的 convert_lora_to_gguf.py 转换',
      );
    }
    await _exclusive(() async {
      if (_state.isDownloading) {
        throw LocalModelException(_downloadBusyMessage('导入 LoRA 适配器'));
      }
      LocalLoraAdapter adapter;
      try {
        adapter = await _store.saveLora(
          fileName: source.name,
          openRead: source.openRead,
          expectedBytes: source.sizeBytes,
        );
      } on LocalModelException {
        rethrow;
      } catch (error) {
        throw LocalModelException(_describeLoraSaveError(error));
      }
      await _unloadLocked();
      try {
        await _getDb().setSetting(SettingsKeys.localModelLoraEnabled, 'true');
        await _getDb().setSetting(
          SettingsKeys.localModelLoraScale,
          _state.loraScale.toStringAsFixed(2),
        );
      } catch (_) {
        // Persistence is best-effort; the imported adapter stays active.
      }
      _update(
        _state.copyWith(
          loraAdapter: adapter,
          loraEnabled: true,
          loadError: null,
        ),
      );
    });
  }

  /// Downloads a first-party GGUF LoRA adapter from the catalog, stores it in
  /// the LoRA slot, enables it and releases the loaded model so the next
  /// request reloads with the adapter applied.
  Future<void> downloadLoraPreset(LocalLoraPreset preset) async {
    await initialize();
    if (!_state.supported) {
      throw LocalModelException(_state.unsupportedReason ?? '当前设备不支持本地模型');
    }
    if (_state.downloadingTier != null) {
      throw LocalModelException('模型下载中，请等待完成或取消后再下载 LoRA 适配器');
    }
    if (_state.isDownloadingLora) {
      throw LocalModelException('已有 LoRA 适配器正在下载，请等待完成或取消');
    }
    if (_state.isDownloadingNpu) {
      throw LocalModelException('NPU 运行库下载中，请等待完成或取消后再下载 LoRA 适配器');
    }
    if (_state.isLoraPresetInstalled(preset)) return;

    final token = ModelDownloadCancelToken();
    _loraDownloadToken = token;
    _update(
      _state.copyWith(
        downloadingLoraId: preset.id,
        loraDownloadProgress: 0,
        loraDownloadReceivedBytes: 0,
        loraDownloadTotalBytes: preset.sizeBytes,
        downloadError: null,
      ),
    );

    try {
      final adapter = await _store.downloadLora(
        preset,
        source: _state.downloadSource,
        cancelToken: token,
        onProgress: (received, total) {
          if (_disposed || !identical(_loraDownloadToken, token)) return;
          final fraction = total > 0
              ? (received / total).clamp(0.0, 1.0).toDouble()
              : 0.0;
          _update(
            _state.copyWith(
              loraDownloadProgress: fraction,
              loraDownloadReceivedBytes: received,
              loraDownloadTotalBytes: total,
            ),
          );
        },
      );
      if (token.isCancelled) throw const LocalModelDownloadCancelled();
      if (_disposed || !identical(_loraDownloadToken, token)) return;

      await _exclusive(_unloadLocked);
      try {
        await _getDb().setSetting(SettingsKeys.localModelLoraEnabled, 'true');
        await _getDb().setSetting(
          SettingsKeys.localModelLoraScale,
          _state.loraScale.toStringAsFixed(2),
        );
      } catch (_) {
        // Persistence is best-effort; the downloaded adapter stays active.
      }
      if (_disposed || !identical(_loraDownloadToken, token)) return;
      _update(
        _state.copyWith(
          loraAdapter: adapter,
          loraEnabled: true,
          downloadingLoraId: null,
          loraDownloadProgress: 1,
          loraDownloadReceivedBytes: preset.sizeBytes,
          loraDownloadTotalBytes: preset.sizeBytes,
          downloadError: null,
          loadError: null,
        ),
      );
    } on LocalModelDownloadCancelled {
      if (identical(_loraDownloadToken, token)) {
        _update(
          _state.copyWith(
            downloadingLoraId: null,
            loraDownloadProgress: 0,
            loraDownloadReceivedBytes: 0,
            loraDownloadTotalBytes: 0,
            downloadError: null,
          ),
        );
      }
    } on LocalModelException catch (error) {
      if (identical(_loraDownloadToken, token)) {
        _update(
          _state.copyWith(
            downloadingLoraId: null,
            downloadError: error.message,
          ),
        );
      }
      rethrow;
    } catch (error) {
      final message = _describeLoraDownloadError(error);
      if (identical(_loraDownloadToken, token)) {
        _update(
          _state.copyWith(downloadingLoraId: null, downloadError: message),
        );
      }
      throw LocalModelException(message);
    } finally {
      if (identical(_loraDownloadToken, token)) _loraDownloadToken = null;
    }
  }

  /// Enables or disables the imported LoRA adapter. Reloads the model so the
  /// change takes effect immediately on the next request.
  Future<void> setLoraEnabled(bool enabled) async {
    await initialize();
    if (_state.loraAdapter == null) {
      throw LocalModelException('尚未导入 LoRA 适配器');
    }
    if (_state.isDownloading) {
      throw LocalModelException(_downloadBusyMessage('调整 LoRA 适配器'));
    }
    await _exclusive(() async {
      if (_state.isDownloading) {
        throw LocalModelException(_downloadBusyMessage('调整 LoRA 适配器'));
      }
      final previous = _state.loraEnabled;
      if (previous == enabled) return;
      _update(_state.copyWith(loraEnabled: enabled, loadError: null));
      try {
        await _getDb().setSetting(
          SettingsKeys.localModelLoraEnabled,
          enabled ? 'true' : 'false',
        );
      } catch (error) {
        if (_state.loraEnabled == enabled) {
          _update(_state.copyWith(loraEnabled: previous));
        }
        throw LocalModelException(_describeLoraSaveError(error));
      }
      await _applyLoraChangeLocked();
    });
  }

  /// Applies current LoRA preferences to an already-loaded model via hot-swap
  /// when possible, otherwise falls back to unloading so next inference loads
  /// with the updated adapter configuration.
  Future<void> _applyLoraChangeLocked({bool allowHotSwap = true}) async {
    final loadedTier = _state.loadedTier;
    if (allowHotSwap &&
        _runtime.isLoaded &&
        loadedTier != null &&
        loadedTier.supportsCustomLora) {
      final active = _state.isLoraActive ? _state.loraAdapter!.path : null;
      try {
        final ok = await _runtime.updateLora(
          loraPath: active,
          loraScale: _state.loraScale,
        );
        if (ok && _runtime.isLoaded && _state.loadedTier == loadedTier) {
          return;
        }
      } catch (_) {
        // Fall back to reloading on next inference below.
      }
    }
    await _unloadLocked();
  }

  /// Sets the LoRA adapter strength (clamped to the catalog range). Reloads
  /// the model so llama.cpp applies the new scale.
  Future<void> setLoraScale(double scale) async {
    await initialize();
    if (_state.loraAdapter == null) {
      throw LocalModelException('尚未导入 LoRA 适配器');
    }
    if (_state.isDownloading) {
      throw LocalModelException(_downloadBusyMessage('调整 LoRA 适配器'));
    }
    final next = _clampLoraScale(scale);
    await _exclusive(() async {
      if (_state.isDownloading) {
        throw LocalModelException(_downloadBusyMessage('调整 LoRA 适配器'));
      }
      final previous = _state.loraScale;
      if (previous == next) return;
      _update(_state.copyWith(loraScale: next, loadError: null));
      try {
        await _getDb().setSetting(
          SettingsKeys.localModelLoraScale,
          next.toStringAsFixed(2),
        );
      } catch (error) {
        if (_state.loraScale == next) {
          _update(_state.copyWith(loraScale: previous));
        }
        throw LocalModelException(_describeLoraSaveError(error));
      }
      await _applyLoraChangeLocked();
    });
  }

  /// Removes the imported LoRA adapter and resets its preferences.
  Future<void> removeLora() async {
    await initialize();
    if (_state.isDownloading) {
      throw LocalModelException(_downloadBusyMessage('移除 LoRA 适配器'));
    }
    await _exclusive(() async {
      if (_state.isDownloading) {
        throw LocalModelException(_downloadBusyMessage('移除 LoRA 适配器'));
      }
      if (_state.loraAdapter == null) return;
      final loadedTier = _state.loadedTier;
      var hotRemoved = false;
      if (_runtime.isLoaded &&
          loadedTier != null &&
          loadedTier.supportsCustomLora) {
        try {
          hotRemoved = await _runtime.updateLora(
            loraPath: null,
            loraScale: _state.loraScale,
          );
        } catch (_) {
          hotRemoved = false;
        }
      }
      if (!hotRemoved) await _unloadLocked();
      await _store.removeLora();
      try {
        await _getDb().setSetting(SettingsKeys.localModelLoraEnabled, '');
        await _getDb().setSetting(SettingsKeys.localModelLoraScale, '');
      } catch (_) {
        // The database may already be cleared.
      }
      _update(
        _state.copyWith(
          loraAdapter: null,
          loraEnabled: true,
          loraScale: LocalModelCatalog.loraDefaultScale,
          loadError: null,
        ),
      );
    });
  }

  static double _clampLoraScale(double scale) {
    final clamped = scale
        .clamp(LocalModelCatalog.loraMinScale, LocalModelCatalog.loraMaxScale)
        .toDouble();
    return (clamped * 100).round() / 100;
  }

  static String _describeLoraSaveError(Object error) {
    final raw = error.toString().toLowerCase();
    if (raw.contains('space') || raw.contains('enospc')) {
      return '手机存储空间不足，无法保存 LoRA 适配器';
    }
    return '保存 LoRA 适配器失败，请检查文件是否可读后重试';
  }

  /// Imports a vendor NPU runtime library (`.so`) into app-private storage.
  /// Importing a dispatcher replaces any previous vendor dispatcher. The
  /// loaded model is released and the NPU probe refreshed.
  Future<void> importNpuLibrary(LocalNpuLibraryImport source) async {
    await initialize();
    if (!_state.supported) {
      throw LocalModelException(_state.unsupportedReason ?? '当前设备不支持本地模型');
    }
    if (_state.isDownloading) {
      throw LocalModelException(_downloadBusyMessage('导入 NPU 运行库'));
    }
    final name = source.name.replaceAll('\\', '/').split('/').last;
    if (!name.toLowerCase().endsWith('.so')) {
      throw LocalModelException(
        '请选择 .so 格式的厂商 NPU 运行库（如 libLiteRtDispatch_Qualcomm.so）',
      );
    }
    await _exclusive(() async {
      if (_state.isDownloading) {
        throw LocalModelException(_downloadBusyMessage('导入 NPU 运行库'));
      }
      LocalNpuDispatch dispatch;
      try {
        dispatch = await _store.saveNpuLibrary(
          fileName: name,
          openRead: source.openRead,
          expectedBytes: source.sizeBytes,
        );
      } on LocalModelException {
        rethrow;
      } catch (error) {
        throw LocalModelException(_describeNpuSaveError(error));
      }
      await _unloadLocked();
      final probe = await _runNpuProbe(dispatch);
      _update(
        _state.copyWith(
          npuDispatch: dispatch,
          npuAvailable: probe.available,
          npuVendor: probe.vendor,
          npuProbeMessage: probe.reason,
          loadError: null,
        ),
      );
    });
  }

  /// Removes every imported NPU runtime library and refreshes the probe.
  Future<void> removeNpuLibrary() async {
    await initialize();
    if (_state.isDownloading) {
      throw LocalModelException(_downloadBusyMessage('移除 NPU 运行库'));
    }
    await _exclusive(() async {
      if (_state.isDownloading) {
        throw LocalModelException(_downloadBusyMessage('移除 NPU 运行库'));
      }
      if (_state.npuDispatch == null) return;
      await _unloadLocked();
      await _store.removeNpuDispatch();
      final probe = await _runNpuProbe(null);
      _update(
        _state.copyWith(
          npuDispatch: null,
          npuAvailable: probe.available,
          npuVendor: probe.vendor,
          npuProbeMessage: probe.reason,
          loadError: null,
        ),
      );
    });
  }

  /// One-tap NPU adaptation: detects the phone SoC, downloads the matching
  /// official LiteRT NPU runtime (plus Qualcomm's QNN runtime when needed),
  /// installs it into app-private storage and switches to NPU-first inference.
  ///
  /// Devices without a public NPU runtime (or unsupported OS builds) keep
  /// using GPU acceleration and report a friendly reason instead of asking the
  /// user to hunt for vendor `.so` files.
  Future<void> adaptNpu() async {
    await initialize();
    if (!_state.supported) {
      throw LocalModelException(_state.unsupportedReason ?? '当前设备不支持本地模型');
    }
    if (_state.isDownloading) {
      throw LocalModelException(_downloadBusyMessage('适配 NPU'));
    }

    var info = _state.deviceInfo;
    if (info == null) {
      info = await _runDeviceInfoProbe();
      if (info != null && !_disposed) {
        _update(_state.copyWith(deviceInfo: info));
      }
    }
    if (info == null) {
      throw LocalModelException('未能识别当前手机芯片，将自动使用 GPU 加速，无需额外配置');
    }
    final spec = LocalModelCatalog.npuRuntimeForDevice(info);
    if (spec == null) {
      throw LocalModelException('当前手机自动使用 GPU 加速，无需额外配置');
    }
    final unsupported = spec.unsupportedReason(info);
    if (unsupported != null) {
      throw LocalModelException(unsupported);
    }

    if (_state.npuAvailable) {
      await _enableNpuAccelerator();
      return;
    }

    final token = ModelDownloadCancelToken();
    _npuDownloadToken = token;
    final total = spec.totalDownloadBytes;
    _update(
      _state.copyWith(
        npuDownloading: true,
        npuDownloadProgress: 0,
        npuDownloadReceivedBytes: 0,
        npuDownloadTotalBytes: total,
        downloadError: null,
      ),
    );

    try {
      final dispatch = await _store.downloadNpuRuntime(
        spec,
        hexagonVersion: info.hexagonVersion,
        source: _state.downloadSource,
        cancelToken: token,
        onProgress: (received, reportedTotal) {
          if (_disposed || !identical(_npuDownloadToken, token)) return;
          final safeTotal = reportedTotal > 0 ? reportedTotal : total;
          final fraction = safeTotal > 0
              ? (received / safeTotal).clamp(0.0, 1.0).toDouble()
              : 0.0;
          _update(
            _state.copyWith(
              npuDownloadProgress: fraction,
              npuDownloadReceivedBytes: received,
              npuDownloadTotalBytes: safeTotal,
            ),
          );
        },
      );
      if (token.isCancelled) throw const LocalModelDownloadCancelled();
      if (_disposed || !identical(_npuDownloadToken, token)) return;

      late LocalNpuProbeResult probe;
      await _exclusive(() async {
        await _unloadLocked();
        probe = await _runNpuProbe(dispatch);
        if (probe.available) {
          _update(
            _state.copyWith(
              npuDispatch: dispatch,
              npuAvailable: true,
              npuVendor: probe.vendor,
              npuProbeMessage: null,
              accelerator: LocalModelAccelerator.npu,
              loadError: null,
            ),
          );
          try {
            await _getDb().setSetting(
              SettingsKeys.localModelAccelerator,
              LocalModelAccelerator.npu.name,
            );
          } catch (_) {
            // The in-memory preference still applies for this session.
          }
        } else {
          _update(
            _state.copyWith(
              npuDispatch: dispatch,
              npuAvailable: false,
              npuVendor: probe.vendor,
              npuProbeMessage: probe.reason,
            ),
          );
        }
      });
      if (_disposed || !identical(_npuDownloadToken, token)) return;
      if (!probe.available) {
        final message = probe.reason ?? 'NPU 运行库已下载，但当前设备暂不可用，将自动使用 GPU 加速';
        _update(_state.copyWith(npuDownloading: false, downloadError: message));
        throw LocalModelException(message);
      }
      _update(
        _state.copyWith(
          npuDownloading: false,
          npuDownloadProgress: 1,
          npuDownloadReceivedBytes: total,
          npuDownloadTotalBytes: total,
          downloadError: null,
          loadError: null,
        ),
      );
    } on LocalModelDownloadCancelled {
      if (identical(_npuDownloadToken, token)) {
        _update(
          _state.copyWith(
            npuDownloading: false,
            npuDownloadProgress: 0,
            npuDownloadReceivedBytes: 0,
            npuDownloadTotalBytes: 0,
            downloadError: null,
          ),
        );
      }
    } on LocalModelException catch (error) {
      if (identical(_npuDownloadToken, token)) {
        _update(
          _state.copyWith(npuDownloading: false, downloadError: error.message),
        );
      }
      rethrow;
    } catch (error) {
      final message = _describeNpuDownloadError(error);
      if (identical(_npuDownloadToken, token)) {
        _update(_state.copyWith(npuDownloading: false, downloadError: message));
      }
      throw LocalModelException(message);
    } finally {
      if (identical(_npuDownloadToken, token)) _npuDownloadToken = null;
    }
  }

  Future<void> _enableNpuAccelerator() async {
    await _exclusive(() async {
      if (_state.isDownloading) {
        throw LocalModelException(_downloadBusyMessage('适配 NPU'));
      }
      final previous = _state.accelerator;
      if (previous == LocalModelAccelerator.npu) return;
      _update(
        _state.copyWith(
          accelerator: LocalModelAccelerator.npu,
          loadError: null,
        ),
      );
      try {
        await _getDb().setSetting(
          SettingsKeys.localModelAccelerator,
          LocalModelAccelerator.npu.name,
        );
      } catch (_) {
        // The in-memory preference still applies for this session.
      }
      await _unloadLocked();
    });
  }

  static String _describeNpuDownloadError(Object error) {
    if (error is LocalModelException) return error.message;
    final raw = error.toString().toLowerCase();
    if (raw.contains('space')) return '手机存储空间不足，无法保存 NPU 运行库';
    if (raw.contains('timeout') || raw.contains('timed out')) {
      return '下载超时，请检查网络后重试';
    }
    return 'NPU 运行库下载失败，请检查网络后重试';
  }

  static String _describeNpuSaveError(Object error) {
    final raw = error.toString().toLowerCase();
    if (raw.contains('space') || raw.contains('enospc')) {
      return '手机存储空间不足，无法保存 NPU 运行库';
    }
    return '保存 NPU 运行库失败，请检查文件是否可读后重试';
  }

  /// Switches how much CPU/GPU headroom inference may take. A loaded model is
  /// released so the next request reloads with the new thread and layer
  /// settings.
  Future<void> setPerformanceMode(LocalModelPerformanceMode mode) async {
    await initialize();
    if (_state.isDownloading) {
      throw LocalModelException(_downloadBusyMessage('切换性能模式'));
    }
    await _exclusive(() async {
      if (_state.isDownloading) {
        throw LocalModelException(_downloadBusyMessage('切换性能模式'));
      }
      final previous = _state.performanceMode;
      if (previous == mode) return;
      _update(_state.copyWith(performanceMode: mode, loadError: null));
      try {
        await _getDb().setSetting(
          SettingsKeys.localModelPerformance,
          mode.name,
        );
      } catch (_) {
        if (_state.performanceMode == mode) {
          _update(_state.copyWith(performanceMode: previous));
        }
        rethrow;
      }
      await _unloadLocked();
    });
  }

  /// Switches between GPU-first, NPU-first (with GPU/CPU fallback) and
  /// CPU-only inference. A loaded model is released so the next request
  /// reloads with the new accelerator preference.
  Future<void> setAccelerator(LocalModelAccelerator accelerator) async {
    await initialize();
    if (_state.isDownloading) {
      throw LocalModelException(_downloadBusyMessage('切换加速方式'));
    }
    // Queue behind any in-flight load or generation so a model loaded with the
    // previous preference is released before the new one takes effect.
    await _exclusive(() async {
      if (_state.isDownloading) {
        throw LocalModelException(_downloadBusyMessage('切换加速方式'));
      }
      final previous = _state.accelerator;
      if (previous == accelerator) return;
      _update(_state.copyWith(accelerator: accelerator, loadError: null));
      try {
        await _getDb().setSetting(
          SettingsKeys.localModelAccelerator,
          accelerator.name,
        );
      } catch (_) {
        if (_state.accelerator == accelerator) {
          _update(_state.copyWith(accelerator: previous));
        }
        rethrow;
      }
      await _unloadLocked();
    });
  }

  /// Switches the preferred download endpoint. The other endpoint remains an
  /// automatic fallback when the preferred one fails.
  Future<void> setDownloadSource(LocalModelDownloadSource source) async {
    await initialize();
    if (_state.isDownloading) {
      throw LocalModelException(_downloadBusyMessage('切换下载源'));
    }
    final previous = _state.downloadSource;
    if (previous == source) return;
    _update(_state.copyWith(downloadSource: source));
    try {
      await _getDb().setSetting(SettingsKeys.localModelSource, source.name);
    } catch (_) {
      if (_state.downloadSource == source) {
        _update(_state.copyWith(downloadSource: previous));
      }
      rethrow;
    }
  }

  Future<void> selectTier(LocalModelTier tier) async {
    await initialize();
    if (!_state.supported) {
      throw LocalModelException(_state.unsupportedReason ?? '当前设备不支持本地模型');
    }
    if (_state.isDownloading) {
      throw LocalModelException(_downloadBusyMessage('切换档位'));
    }
    if (_state.selectedTier == tier) return;
    await _getDb().setSetting(SettingsKeys.localModelTier, tier.name);
    _update(_state.copyWith(selectedTier: tier, loadError: null));
    if (_state.loadedTier != null && _state.loadedTier != tier) {
      await unload();
    }
  }

  /// Downloads [tier] and selects it once complete. If another tier is
  /// currently selected it keeps working while this download runs.
  Future<void> download(LocalModelTier tier) async {
    await initialize();
    if (!_state.supported) {
      throw LocalModelException(_state.unsupportedReason ?? '当前设备不支持本地模型');
    }
    if (_state.downloadingTier != null) {
      throw LocalModelException('已有模型正在下载，请等待完成或取消');
    }
    if (_state.downloadingLoraId != null) {
      throw LocalModelException('LoRA 适配器下载中，请等待完成或取消后再下载模型');
    }
    if (_state.isDownloadingNpu) {
      throw LocalModelException('NPU 运行库下载中，请等待完成或取消后再下载模型');
    }
    if (_state.isInstalled(tier)) {
      if (_state.selectedTier != tier) await selectTier(tier);
      return;
    }

    final spec = LocalModelCatalog.of(tier);
    final token = ModelDownloadCancelToken();
    _downloadToken = token;
    _update(
      _state.copyWith(
        downloadingTier: tier,
        downloadProgress: 0,
        downloadReceivedBytes: 0,
        downloadTotalBytes: spec.totalBytes,
        downloadError: null,
      ),
    );

    try {
      await _store.download(
        spec,
        source: _state.downloadSource,
        cancelToken: token,
        onProgress: (received, total) {
          if (_disposed || !identical(_downloadToken, token)) return;
          final fraction = total > 0
              ? (received / total).clamp(0.0, 1.0).toDouble()
              : 0.0;
          _update(
            _state.copyWith(
              downloadProgress: fraction,
              downloadReceivedBytes: received,
              downloadTotalBytes: total,
            ),
          );
        },
      );
      if (token.isCancelled) throw const LocalModelDownloadCancelled();
      if (_disposed || !identical(_downloadToken, token)) return;

      try {
        await _getDb().setSetting(SettingsKeys.localModelTier, tier.name);
      } catch (_) {
        // Selection still updates in memory; persistence retries on next tap.
      }
      _update(
        _state.copyWith(
          selectedTier: tier,
          installedTiers: {..._state.installedTiers, tier},
          downloadingTier: null,
          downloadProgress: 1,
          downloadReceivedBytes: spec.totalBytes,
          downloadTotalBytes: spec.totalBytes,
          downloadError: null,
          loadError: null,
        ),
      );
      if (_state.loadedTier != null && _state.loadedTier != tier) {
        await unload();
      }
    } on LocalModelDownloadCancelled {
      if (identical(_downloadToken, token)) {
        _update(
          _state.copyWith(
            downloadingTier: null,
            downloadProgress: 0,
            downloadReceivedBytes: 0,
            downloadError: null,
          ),
        );
      }
    } on LocalModelException catch (error) {
      if (identical(_downloadToken, token)) {
        _update(
          _state.copyWith(downloadingTier: null, downloadError: error.message),
        );
      }
      rethrow;
    } catch (error) {
      final message = _describeDownloadError(error);
      if (identical(_downloadToken, token)) {
        _update(_state.copyWith(downloadingTier: null, downloadError: message));
      }
      throw LocalModelException(message);
    } finally {
      if (identical(_downloadToken, token)) _downloadToken = null;
    }
  }

  void cancelDownload() {
    _downloadToken?.cancel();
    _loraDownloadToken?.cancel();
    _npuDownloadToken?.cancel();
  }

  Future<void> deleteTier(LocalModelTier tier) async {
    await initialize();
    if (_state.downloadingTier == tier) {
      throw LocalModelException('请先取消正在进行的下载');
    }
    if (_state.loadedTier == tier) {
      await unload();
    }
    await _store.remove(LocalModelCatalog.of(tier));
    final installed = {..._state.installedTiers}..remove(tier);
    _update(
      _state.copyWith(
        installedTiers: installed,
        downloadError: null,
        loadError: null,
      ),
    );
  }

  Future<void> unload() => _exclusive(_unloadLocked);

  Future<void> _unloadLocked() async {
    if (_state.loadedTier == null && !_runtime.isLoaded) return;
    try {
      await _runtime.unload();
    } catch (_) {
      // Releasing memory is best-effort.
    }
    _update(
      _state.copyWith(
        loadedTier: null,
        loadedDevice: null,
        fellBackToCpu: false,
        fellBackFromNpu: false,
        loadError: null,
      ),
    );
  }

  /// Cancels any download, unloads the model and removes every tier. Used by
  /// "清空本机数据".
  Future<void> resetAll() async {
    _resetGeneration++;
    final token = _downloadToken;
    _downloadToken = null;
    token?.cancel();
    final loraToken = _loraDownloadToken;
    _loraDownloadToken = null;
    loraToken?.cancel();
    final npuToken = _npuDownloadToken;
    _npuDownloadToken = null;
    npuToken?.cancel();
    await _exclusive(() async {
      try {
        await _runtime.unload();
      } catch (_) {
        // Best-effort cleanup.
      }
    });
    for (final tier in LocalModelTier.values) {
      try {
        await _store.remove(LocalModelCatalog.of(tier));
      } catch (_) {
        // Best-effort cleanup; the remaining tier is re-detected on restart.
      }
    }
    try {
      await _store.removeLora();
    } catch (_) {
      // Best-effort cleanup; a leftover adapter is re-detected on restart.
    }
    try {
      await _store.removeNpuDispatch();
    } catch (_) {
      // Best-effort cleanup; leftover libraries are re-detected on restart.
    }
    try {
      await _getDb().setSetting(SettingsKeys.localModelTier, '');
      await _getDb().setSetting(SettingsKeys.localModelSource, '');
      await _getDb().setSetting(SettingsKeys.localModelAccelerator, '');
      await _getDb().setSetting(SettingsKeys.localModelPerformance, '');
      await _getDb().setSetting(SettingsKeys.localModelLoraEnabled, '');
      await _getDb().setSetting(SettingsKeys.localModelLoraScale, '');
    } catch (_) {
      // The database may already be cleared.
    }
    final probe = await _runNpuProbe(null);
    final deviceInfo = await _runDeviceInfoProbe();
    _update(
      LocalModelState(
        initialized: true,
        supported: _platform.supported,
        unsupportedReason: _platform.reason,
        npuAvailable: probe.available,
        npuVendor: probe.vendor,
        npuProbeMessage: probe.reason,
        deviceInfo: deviceInfo,
      ),
    );
    // Invalidate any initialize() that started while this reset was running.
    _resetGeneration++;
    _initFuture = null;
  }

  /// Runs [messages] on [tier], loading the model on demand.
  Future<String> complete({
    required LocalModelTier tier,
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    double temperature = 0.1,
    bool jsonMode = true,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    await initialize();
    if (!_state.supported) {
      throw LocalModelException(_state.unsupportedReason ?? '当前设备不支持本地模型');
    }
    final needsVision = messages.any((message) => message.imagePath != null);
    if (needsVision && !tier.supportsVision) {
      throw LocalModelException(
        tier == LocalModelTier.lite
            ? liteVisionUnsupportedMessage
            : textOnlyVisionUnsupportedMessage,
      );
    }
    if (!_state.isInstalled(tier)) {
      throw LocalModelException(
        '本地模型尚未下载，请到「我的 → AI 功能 → 本地模型」下载 ${tier.label}',
      );
    }
    final paths = await _store.locate(LocalModelCatalog.of(tier));
    if (paths == null) {
      throw LocalModelException('本地模型文件不完整，请重新下载 ${tier.label}');
    }

    final needsModelLoad = _state.loadedTier != tier || !_runtime.isLoaded;
    final loraPathForLoad = tier.supportsCustomLora && _state.isLoraActive
        ? _state.loraAdapter!.path
        : null;
    if (needsModelLoad) {
      onProgress?.call(
        RecognitionProgress(
          stage: loraPathForLoad != null
              ? RecognitionStage.loadingLora
              : RecognitionStage.loadingModel,
          message: loraPathForLoad != null ? '正在加载本地模型并挂载 LoRA' : null,
          maxTokens: maxTokens,
        ),
      );
    }
    return _exclusive(() async {
      await _ensureLoadedLocked(tier, paths);
      try {
        return await _runtime.complete(
          tier: tier,
          messages: messages,
          maxTokens: maxTokens,
          temperature: temperature,
          jsonMode: jsonMode,
          onProgress: onProgress,
        );
      } on LocalModelException {
        rethrow;
      } catch (error) {
        throw LocalModelException(_describeInferenceError(error));
      } finally {
        // Sync even on failure: the runtime may have reloaded on CPU (GGUF)
        // or fallen back during LiteRT-LM engine creation before throwing.
        _syncRuntimeDevice();
      }
    });
  }

  /// Mirrors the runtime's active device after a load or first generation,
  /// which is when LiteRT-LM can report a GPU -> CPU fallback.
  void _syncRuntimeDevice() {
    if (_state.loadedTier == null) return;
    if (!_runtime.isLoaded) {
      // A failed GPU decode retry can unload the engine without reloading.
      _update(
        _state.copyWith(
          loadedTier: null,
          loadedDevice: null,
          fellBackToCpu: false,
          fellBackFromNpu: false,
        ),
      );
      return;
    }
    final device = _runtime.activeDevice;
    final fellBack = _runtime.fellBackToCpu;
    final fellBackFromNpu = _runtime.fellBackFromNpu;
    if (_state.loadedDevice == device &&
        _state.fellBackToCpu == fellBack &&
        _state.fellBackFromNpu == fellBackFromNpu) {
      return;
    }
    _update(
      _state.copyWith(
        loadedDevice: device,
        fellBackToCpu: fellBack,
        fellBackFromNpu: fellBackFromNpu,
      ),
    );
  }

  Future<void> _ensureLoadedLocked(
    LocalModelTier tier,
    LocalModelPaths paths,
  ) async {
    if (_state.loadedTier == tier && _runtime.isLoaded) return;
    _update(_state.copyWith(loadingTier: tier, loadError: null));
    try {
      if (_runtime.isLoaded) await _runtime.unload();
      final loraPath = tier.supportsCustomLora && _state.isLoraActive
          ? _state.loraAdapter!.path
          : null;
      await _runtime.load(
        tier: tier,
        modelPath: paths.modelPath,
        projectorPath: paths.projectorPath,
        accelerator: _state.accelerator,
        npuDispatchDir: _state.npuDispatch?.directoryPath,
        performanceMode: _state.performanceMode,
        loraPath: loraPath,
        loraScale: _state.loraScale,
      );
      _update(
        _state.copyWith(
          loadedTier: tier,
          loadedDevice: _runtime.activeDevice,
          fellBackToCpu: _runtime.fellBackToCpu,
          fellBackFromNpu: _runtime.fellBackFromNpu,
          loadingTier: null,
          loadError: null,
        ),
      );
    } on LocalModelException catch (error) {
      _update(
        _state.copyWith(
          loadedTier: null,
          loadedDevice: null,
          fellBackToCpu: false,
          fellBackFromNpu: false,
          loadingTier: null,
          loadError: error.message,
        ),
      );
      rethrow;
    } catch (error) {
      final message = _describeInferenceError(error);
      _update(
        _state.copyWith(
          loadedTier: null,
          loadedDevice: null,
          fellBackToCpu: false,
          fellBackFromNpu: false,
          loadingTier: null,
          loadError: message,
        ),
      );
      throw LocalModelException(message);
    }
  }

  Future<T> _exclusive<T>(Future<T> Function() action) {
    final completer = Completer<void>();
    final previous = _queue;
    _queue = completer.future;
    return previous.then((_) => action()).whenComplete(completer.complete);
  }

  void _update(LocalModelState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  static String _describeDownloadError(Object error) {
    if (error is LocalModelException) return error.message;
    final raw = error.toString().toLowerCase();
    if (raw.contains('space')) return '手机存储空间不足，无法下载本地模型';
    if (raw.contains('timeout') || raw.contains('timed out')) {
      return '下载超时，请检查网络后重试';
    }
    return '模型下载失败，请检查网络后重试';
  }

  static String _describeLoraDownloadError(Object error) {
    if (error is LocalModelException) return error.message;
    final raw = error.toString().toLowerCase();
    if (raw.contains('space')) return '手机存储空间不足，无法下载 LoRA 适配器';
    if (raw.contains('timeout') || raw.contains('timed out')) {
      return '下载超时，请检查网络后重试';
    }
    return 'LoRA 适配器下载失败，请检查网络后重试';
  }

  static String _describeInferenceError(Object error) {
    if (error is LocalModelException) return error.message;
    final raw = error.toString();
    final lower = raw.toLowerCase();
    if (lower.contains('out of memory') ||
        lower.contains('failed to allocate') ||
        lower.contains('bad_alloc')) {
      return '本地模型内存不足，请关闭其他应用，或切换到 0.8B 极速档';
    }
    final detail = raw.length > 160 ? '${raw.substring(0, 160)}…' : raw;
    return '本地模型推理失败：$detail';
  }

  @override
  void dispose() {
    _disposed = true;
    final token = _downloadToken;
    _downloadToken = null;
    token?.cancel();
    final loraToken = _loraDownloadToken;
    _loraDownloadToken = null;
    loraToken?.cancel();
    final npuToken = _npuDownloadToken;
    _npuDownloadToken = null;
    npuToken?.cancel();
    unawaited(_runtime.dispose());
    super.dispose();
  }
}
