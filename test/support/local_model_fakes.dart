import 'dart:async';

import 'package:llamadart/llamadart.dart' show ModelDownloadCancelToken;
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/models/recognition_progress.dart';
import 'package:qingka/core/services/local_model_runtime.dart';
import 'package:qingka/core/services/local_model_service.dart';
import 'package:qingka/core/services/local_model_store.dart';

class FakeLocalRuntime implements LocalModelRuntime {
  FakeLocalRuntime({bool hotLora = false}) : hotLoraSupported = hotLora;

  bool loaded = false;
  LocalModelTier? tier;
  int loadCount = 0;
  int unloadCount = 0;
  Completer<void>? unloadGate;
  final List<LocalModelTier> loadedTiers = [];
  final List<String> loadedPaths = [];
  final List<String> projectorPaths = [];
  final List<LocalModelAccelerator> accelerators = [];
  final List<String?> npuDispatchDirs = [];
  final List<LocalModelPerformanceMode> performanceModes = [];
  final List<String?> loraPaths = [];
  final List<double> loraScales = [];
  final List<List<LocalPromptMessage>> prompts = [];
  final List<int> maxTokensUsed = [];
  final List<bool> jsonModes = [];
  Future<String> Function(
    LocalModelTier tier,
    List<LocalPromptMessage> messages,
  )?
  onComplete;
  FakeRuntimeFailure? loadFailure;
  FakeRuntimeFailure? completeFailure;

  /// When true, updateLora hot-swap succeeds in place (keeps model loaded).
  bool hotLoraSupported = false;
  final List<({String? loraPath, double loraScale})> loraUpdates = [];
  Object? loraUpdateFailure;

  /// Device reported as active after [load] (and optionally after a
  /// completion via [activeDeviceAfterComplete]).
  LocalModelDevice? activeDeviceValue;
  bool fellBackToCpuValue = false;
  bool fellBackFromNpuValue = false;
  LocalModelDevice? activeDeviceAfterComplete;
  bool? fellBackToCpuAfterComplete;
  bool? fellBackFromNpuAfterComplete;

  @override
  bool get isLoaded => loaded;

  @override
  LocalModelTier? get loadedTier => tier;

  @override
  LocalModelDevice? get activeDevice => activeDeviceValue;

  @override
  bool get fellBackToCpu => fellBackToCpuValue;

  @override
  bool get fellBackFromNpu => fellBackFromNpuValue;

  void Function(RecognitionProgress)? progressToEmit;
  final List<RecognitionProgress> emittedProgress = [];

  @override
  Future<void> load({
    required LocalModelTier tier,
    required String modelPath,
    String? projectorPath,
    LocalModelAccelerator accelerator = LocalModelAccelerator.auto,
    String? npuDispatchDir,
    LocalModelPerformanceMode performanceMode =
        LocalModelPerformanceMode.balanced,
    String? loraPath,
    double loraScale = LocalModelCatalog.loraDefaultScale,
  }) async {
    loadCount++;
    accelerators.add(accelerator);
    npuDispatchDirs.add(npuDispatchDir);
    performanceModes.add(performanceMode);
    final failure = loadFailure;
    if (failure != null) throw failure;
    loaded = true;
    this.tier = tier;
    loadedTiers.add(tier);
    loadedPaths.add(modelPath);
    projectorPaths.add(projectorPath ?? '');
    loraPaths.add(loraPath);
    loraScales.add(loraScale);
  }

  @override
  Future<String> complete({
    required LocalModelTier tier,
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    required double temperature,
    required bool jsonMode,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    prompts.add(messages);
    maxTokensUsed.add(maxTokens);
    jsonModes.add(jsonMode);
    final failure = completeFailure;
    if (failure != null) throw failure;
    final handler = onComplete;
    final toEmit = progressToEmit;
    if (toEmit != null) {
      onProgress?.call(
        const RecognitionProgress(stage: RecognitionStage.generating),
      );
    }
    final result = handler == null ? '{}' : await handler(tier, messages);
    if (activeDeviceAfterComplete != null) {
      activeDeviceValue = activeDeviceAfterComplete;
    }
    if (fellBackToCpuAfterComplete != null) {
      fellBackToCpuValue = fellBackToCpuAfterComplete!;
    }
    if (fellBackFromNpuAfterComplete != null) {
      fellBackFromNpuValue = fellBackFromNpuAfterComplete!;
    }
    return result;
  }

  @override
  Future<bool> updateLora({
    String? loraPath,
    double loraScale = LocalModelCatalog.loraDefaultScale,
  }) async {
    final failure = loraUpdateFailure;
    if (failure != null) throw failure;
    if (!hotLoraSupported || !loaded) return false;
    loraUpdates.add((loraPath: loraPath, loraScale: loraScale));
    return true;
  }

  @override
  Future<void> unload() async {
    final gate = unloadGate;
    if (gate != null) await gate.future;
    unloadCount++;
    loaded = false;
    tier = null;
    activeDeviceValue = null;
    fellBackToCpuValue = false;
    fellBackFromNpuValue = false;
  }

  @override
  Future<void> dispose() async {
    loaded = false;
    tier = null;
    activeDeviceValue = null;
    fellBackToCpuValue = false;
    fellBackFromNpuValue = false;
  }
}

class FakeRuntimeFailure implements Exception {
  FakeRuntimeFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

class FakeLocalStore implements LocalModelStore {
  FakeLocalStore({Set<LocalModelTier>? installed})
    : installed = installed ?? <LocalModelTier>{};

  final Set<LocalModelTier> installed;
  final List<LocalModelTier> locateCalls = [];
  final List<LocalModelTier> downloadCalls = [];
  final List<LocalModelDownloadSource> downloadSources = [];
  final List<LocalModelTier> removed = [];
  Completer<void>? downloadGate;
  Completer<void>? locateGate;
  Object? downloadFailure;
  bool cancelOnProgress = false;

  LocalLoraAdapter? lora;
  int locateLoraCalls = 0;
  int removeLoraCalls = 0;
  final List<String> savedLoraNames = [];
  final List<int?> savedLoraSizes = [];
  final List<String?> savedLoraPresetIds = [];
  Object? saveLoraFailure;
  final List<String> downloadLoraCalls = [];
  final List<LocalModelDownloadSource> downloadLoraSources = [];
  Completer<void>? loraDownloadGate;
  Object? loraDownloadFailure;

  LocalNpuDispatch? npuDispatch;
  int locateNpuCalls = 0;
  int removeNpuCalls = 0;
  final List<String> savedNpuNames = [];
  final List<int?> savedNpuSizes = [];
  Object? saveNpuFailure;
  final List<LocalNpuRuntimeSpec> downloadNpuCalls = [];
  final List<String?> downloadNpuHexagons = [];
  final List<LocalModelDownloadSource> downloadNpuSources = [];
  Completer<void>? npuDownloadGate;
  Object? npuDownloadFailure;

  @override
  Future<LocalModelPaths?> locate(LocalModelSpec spec) async {
    locateCalls.add(spec.tier);
    final gate = locateGate;
    if (gate != null) await gate.future;
    if (!installed.contains(spec.tier)) return null;
    return LocalModelPaths(
      modelPath: '/models/${spec.modelFile.fileName}',
      projectorPath: spec.projectorFile == null
          ? null
          : '/models/${spec.projectorFile!.fileName}',
    );
  }

  @override
  Future<LocalModelPaths> download(
    LocalModelSpec spec, {
    required LocalModelDownloadProgress onProgress,
    required ModelDownloadCancelToken cancelToken,
    LocalModelDownloadSource source = LocalModelDownloadSource.domestic,
  }) async {
    downloadCalls.add(spec.tier);
    downloadSources.add(source);
    onProgress(spec.totalBytes ~/ 4, spec.totalBytes);
    final gate = downloadGate;
    if (gate != null) await gate.future;
    if (cancelToken.isCancelled) {
      throw const LocalModelDownloadCancelled();
    }
    final failure = downloadFailure;
    if (failure != null) throw failure;
    onProgress(spec.totalBytes, spec.totalBytes);
    if (cancelToken.isCancelled) {
      throw const LocalModelDownloadCancelled();
    }
    installed.add(spec.tier);
    return (await locate(spec))!;
  }

  @override
  Future<void> remove(LocalModelSpec spec) async {
    removed.add(spec.tier);
    installed.remove(spec.tier);
  }

  @override
  Future<LocalLoraAdapter?> locateLora() async {
    locateLoraCalls++;
    return lora;
  }

  @override
  Future<LocalLoraAdapter> downloadLora(
    LocalLoraPreset preset, {
    required LocalModelDownloadProgress onProgress,
    required ModelDownloadCancelToken cancelToken,
    LocalModelDownloadSource source = LocalModelDownloadSource.domestic,
  }) async {
    downloadLoraCalls.add(preset.id);
    downloadLoraSources.add(source);
    onProgress(preset.sizeBytes ~/ 4, preset.sizeBytes);
    final gate = loraDownloadGate;
    if (gate != null) await gate.future;
    if (cancelToken.isCancelled) {
      throw const LocalModelDownloadCancelled();
    }
    final failure = loraDownloadFailure;
    if (failure != null) throw failure;
    onProgress(preset.sizeBytes, preset.sizeBytes);
    if (cancelToken.isCancelled) {
      throw const LocalModelDownloadCancelled();
    }
    final adapter = LocalLoraAdapter(
      fileName: preset.file.fileName,
      path: '/models/lora/lora_adapter.gguf',
      sizeBytes: preset.sizeBytes,
      presetId: preset.id,
    );
    lora = adapter;
    return adapter;
  }

  @override
  Future<LocalLoraAdapter> saveLora({
    required String fileName,
    required Stream<List<int>> Function() openRead,
    int? expectedBytes,
    String? presetId,
  }) async {
    savedLoraNames.add(fileName);
    savedLoraSizes.add(expectedBytes);
    savedLoraPresetIds.add(presetId);
    final failure = saveLoraFailure;
    if (failure != null) throw failure;
    final adapter = LocalLoraAdapter(
      fileName: fileName,
      path: '/models/lora/lora_adapter.gguf',
      sizeBytes: expectedBytes ?? 1024,
      presetId: presetId,
    );
    lora = adapter;
    return adapter;
  }

  @override
  Future<void> removeLora() async {
    removeLoraCalls++;
    lora = null;
  }

  @override
  Future<LocalNpuDispatch?> locateNpuDispatch() async {
    locateNpuCalls++;
    return npuDispatch;
  }

  @override
  Future<LocalNpuDispatch> saveNpuLibrary({
    required String fileName,
    required Stream<List<int>> Function() openRead,
    int? expectedBytes,
  }) async {
    savedNpuNames.add(fileName);
    savedNpuSizes.add(expectedBytes);
    final failure = saveNpuFailure;
    if (failure != null) throw failure;
    final existing = npuDispatch;
    final names = <String>{
      if (existing != null && !isNpuDispatcherFileName(fileName))
        ...existing.fileNames,
      if (existing != null && isNpuDispatcherFileName(fileName))
        ...existing.fileNames.where((name) => !isNpuDispatcherFileName(name)),
      fileName,
    }.toList()..sort();
    final dispatch = LocalNpuDispatch(
      directoryPath: '/models/npu',
      fileNames: names,
      sizeBytes: expectedBytes ?? 1024,
    );
    npuDispatch = dispatch;
    return dispatch;
  }

  @override
  Future<LocalNpuDispatch> downloadNpuRuntime(
    LocalNpuRuntimeSpec spec, {
    String? hexagonVersion,
    required LocalModelDownloadProgress onProgress,
    required ModelDownloadCancelToken cancelToken,
    LocalModelDownloadSource source = LocalModelDownloadSource.domestic,
  }) async {
    downloadNpuCalls.add(spec);
    downloadNpuHexagons.add(hexagonVersion);
    downloadNpuSources.add(source);
    final total = spec.totalDownloadBytes;
    onProgress(total ~/ 4, total);
    final gate = npuDownloadGate;
    if (gate != null) await gate.future;
    if (cancelToken.isCancelled) {
      throw const LocalModelDownloadCancelled();
    }
    final failure = npuDownloadFailure;
    if (failure != null) throw failure;
    final entries = spec.entriesForHexagon(hexagonVersion);
    onProgress(total, total);
    if (cancelToken.isCancelled) {
      throw const LocalModelDownloadCancelled();
    }
    final dispatch = LocalNpuDispatch(
      directoryPath: '/models/npu',
      fileNames: [for (final entry in entries) entry.fileName]..sort(),
      sizeBytes: entries.fold(0, (sum, entry) => sum + entry.sizeBytes),
    );
    npuDispatch = dispatch;
    return dispatch;
  }

  @override
  Future<void> removeNpuDispatch() async {
    removeNpuCalls++;
    npuDispatch = null;
  }
}

LocalModelService makeLocalModelService(
  AppDatabase db, {
  FakeLocalRuntime? runtime,
  FakeLocalStore? store,
  LocalModelPlatformSupport platform = const LocalModelPlatformSupport(
    supported: true,
  ),
  LocalNpuProbe? npuProbe,
  LocalDeviceInfoProbe? deviceInfoProbe,
}) {
  return LocalModelService(
    getDb: () => db,
    runtime: runtime ?? FakeLocalRuntime(),
    store: store ?? FakeLocalStore(),
    platform: platform,
    npuProbe: npuProbe ?? _unavailableNpuProbe,
    deviceInfoProbe: deviceInfoProbe,
  );
}

Future<LocalNpuProbeResult> availableNpuProbe(String? dir) async {
  if (dir == null) {
    return const LocalNpuProbeResult(
      available: false,
      reason: '未找到厂商 NPU 运行库（libLiteRtDispatch_*.so）',
    );
  }
  return const LocalNpuProbeResult(available: true, vendor: 'Qualcomm');
}

Future<LocalNpuProbeResult> _unavailableNpuProbe(String? dir) async {
  return const LocalNpuProbeResult(available: false, reason: '测试环境未提供 NPU 运行库');
}
