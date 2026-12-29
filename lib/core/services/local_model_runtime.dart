import 'dart:io';

import 'package:llamadart/llamadart.dart';

import '../models/local_model.dart';
import '../models/recognition_progress.dart';
import '../utils/gguf_metadata.dart';

/// User-facing failure from local model loading, inference or download.
class LocalModelException implements Exception {
  LocalModelException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum LocalChatRole { system, user, assistant }

/// Provider-neutral chat message handed to a [LocalModelRuntime].
///
/// Vision prompts pass a local file path so the runtime can hand it straight
/// to llama.cpp without base64-encoding the image in Dart.
class LocalPromptMessage {
  const LocalPromptMessage.system(this.text)
    : role = LocalChatRole.system,
      imagePath = null;

  const LocalPromptMessage.user(this.text, {this.imagePath})
    : role = LocalChatRole.user;

  const LocalPromptMessage.assistant(this.text)
    : role = LocalChatRole.assistant,
      imagePath = null;

  final LocalChatRole role;
  final String text;
  final String? imagePath;
}

/// Pluggable on-device inference backend. Tests substitute a scripted fake.
abstract class LocalModelRuntime {
  bool get isLoaded;

  LocalModelTier? get loadedTier;

  /// Device the loaded model actually runs on, or null when unknown or no
  /// model is loaded.
  LocalModelDevice? get activeDevice;

  /// True when GPU-first mode fell back to CPU for the loaded model.
  bool get fellBackToCpu;

  /// True when NPU-first mode could not stay on the NPU and fell back to GPU
  /// or CPU for the loaded model.
  bool get fellBackFromNpu;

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
  });

  Future<String> complete({
    required LocalModelTier tier,
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    required double temperature,
    required bool jsonMode,
    void Function(RecognitionProgress)? onProgress,
  });

  /// Hot-swaps the external GGUF LoRA adapter on the already-loaded model
  /// without reloading the base weights. Returns true when applied in place;
  /// false when hot-swap is unsupported or the runtime reloaded the model.
  Future<bool> updateLora({
    String? loraPath,
    double loraScale = LocalModelCatalog.loraDefaultScale,
  });

  Future<void> unload();

  Future<void> dispose();
}

/// Device placement reported by an engine after loading or generating.
class LocalEngineReport {
  const LocalEngineReport({required this.device, this.fellBackFromGpu = false});

  final LocalModelDevice device;

  /// True when the runtime reported a GPU engine fallback to CPU.
  final bool fellBackFromGpu;
}

/// Low-level engine surface used by [LlamaLocalRuntime]. Tests substitute a
/// fake to exercise device selection and fallback without native libraries.
abstract class LocalInferenceEngine {
  Future<void> load({required LlamaModel model, required ModelParams params});

  Future<String> complete({
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    required double temperature,
    required bool jsonMode,
    void Function(RecognitionProgress)? onProgress,
  });

  Future<void> updateLora({String? loraPath, required double loraScale});

  Future<LocalEngineReport?> loadReport();

  void cancelGeneration();

  Future<void> dispose();
}

/// On-device runtime backed by `llamadart`.
///
/// GGUF files run through llama.cpp and `.litertlm` bundles through LiteRT-LM.
/// With [LocalModelAccelerator.auto] both try the GPU first: GGUF requests
/// Vulkan on Android, then OpenCL (the only usable GPU path on Adreno devices,
/// where llama.cpp refuses its proprietary Vulkan driver), and finally the
/// CPU when no GPU backend can load; LiteRT-LM starts on its GPU delegate and
/// the runtime itself retries the CPU when the delegate fails.
/// [LocalModelAccelerator.npu] asks LiteRT-LM for its NPU delegate first
/// (using the installed vendor dispatch directory when supplied), then falls
/// back to GPU and CPU. GGUF tiers (the standard, vision and lite tiers) have
/// no NPU backend in llama.cpp, so they silently use the best GPU path and
/// never report an NPU fallback.
/// [LocalModelAccelerator.cpu] skips accelerator paths entirely.
///
/// [LocalModelPerformanceMode.balanced] leaves headroom for the Flutter UI:
/// GGUF uses at most half the cores (capped at four), half of them for batch
/// threads, and offloads roughly three quarters of its layers to the GPU.
/// [LocalModelPerformanceMode.performance] keeps the previous full-speed
/// configuration.
///
/// Thinking stays disabled for every tier: the 0.8B tier is explicitly
/// non-thinking, and the 2B tiers get faster, more stable JSON for
/// recognition when they answer directly. Recognition prompts are short, so a
/// compact context keeps memory bounded on phones.
class LlamaLocalRuntime implements LocalModelRuntime {
  LlamaLocalRuntime({
    LocalInferenceEngine Function()? engineFactory,
    bool? isAndroid,
    this.processorCount,
    Future<int?> Function(String path)? blockCountReader,
  }) : _engineFactory = engineFactory ?? _LlamaEngineAdapter.new,
       _isAndroid = isAndroid ?? Platform.isAndroid,
       _blockCountReader = blockCountReader ?? readGgufBlockCount;

  final LocalInferenceEngine Function() _engineFactory;

  /// Whether the GGUF GPU path should also try llama.cpp's OpenCL backend.
  /// Android's Qualcomm/Imagination Vulkan drivers are refused by llamadart,
  /// and Adreno GPUs run through OpenCL instead (except Adreno 750).
  final bool _isAndroid;

  /// Overrides the host core count in tests; null uses the real device.
  final int? processorCount;

  /// Reads the GGUF transformer block count for balanced layer offload.
  final Future<int?> Function(String path) _blockCountReader;

  LocalInferenceEngine? _engine;
  LocalModelTier? _tier;
  LocalModelDevice? _activeDevice;
  bool _fellBackToCpu = false;
  bool _fellBackFromNpu = false;

  LocalModelAccelerator _accelerator = LocalModelAccelerator.auto;
  LocalModelPerformanceMode _performanceMode =
      LocalModelPerformanceMode.balanced;
  String? _npuDispatchDir;
  String? _modelPath;
  String? _projectorPath;
  String? _loraPath;
  double _loraScale = LocalModelCatalog.loraDefaultScale;
  bool _isLiteRtLm = false;

  @override
  bool get isLoaded => _engine != null;

  @override
  LocalModelTier? get loadedTier => _tier;

  @override
  LocalModelDevice? get activeDevice => _activeDevice;

  @override
  bool get fellBackToCpu => _fellBackToCpu;

  @override
  bool get fellBackFromNpu => _fellBackFromNpu;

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
    await unload();
    _accelerator = accelerator;
    _performanceMode = performanceMode;
    _npuDispatchDir = npuDispatchDir;
    _modelPath = modelPath;
    _projectorPath = projectorPath;
    _loraPath = loraPath;
    _loraScale = loraScale;
    _isLiteRtLm = _looksLikeLiteRtLm(modelPath);

    if (accelerator == LocalModelAccelerator.cpu) {
      try {
        final engine = await _openEngine(
          tier: tier,
          modelPath: modelPath,
          projectorPath: projectorPath,
          device: ComputeDevice.cpu,
        );
        _adopt(
          engine,
          tier,
          device: LocalModelDevice.cpu,
          fellBackToCpu: false,
          fellBackFromNpu: false,
        );
        await _syncActiveDevice(engine, allowGpuFallback: false);
      } catch (error) {
        throw LocalModelException(
          _describeLoadError(error, loraPath: _loraPath),
        );
      }
      return;
    }

    final fromNpu = accelerator == LocalModelAccelerator.npu;
    if (fromNpu && _isLiteRtLm && _isAndroid) {
      try {
        final engine = await _openEngine(
          tier: tier,
          modelPath: modelPath,
          projectorPath: projectorPath,
          device: ComputeDevice.npu,
          npuDispatchDir: npuDispatchDir,
        );
        _adopt(
          engine,
          tier,
          device: LocalModelDevice.npu,
          fellBackToCpu: false,
          fellBackFromNpu: false,
        );
        await _syncActiveDevice(engine, allowGpuFallback: false);
        if (_activeDevice == LocalModelDevice.npu) return;
        // The engine did not confirm NPU placement; discard it and fall back.
        await _discardEngine();
      } catch (_) {
        // Missing vendor runtime, refused placement or a bundle without NPU
        // metadata: fall through to the GPU-first path.
      }
    }

    if (_isLiteRtLm) {
      // LiteRT-LM's own auto mode requests its GPU delegate and retries the
      // CPU when the engine cannot start; refresh the device from its report.
      try {
        final engine = await _openEngine(
          tier: tier,
          modelPath: modelPath,
          projectorPath: projectorPath,
          device: ComputeDevice.auto,
        );
        _adopt(
          engine,
          tier,
          device: null,
          fellBackToCpu: false,
          fellBackFromNpu: fromNpu,
        );
        await _syncActiveDevice(engine, allowGpuFallback: true);
      } catch (error) {
        throw LocalModelException(_describeLoadError(error));
      }
      return;
    }

    // GGUF: try the GPU backend before falling back. On Android, try Vulkan
    // first for Mali/other GPUs and then OpenCL, since llama.cpp refuses
    // Vulkan on Qualcomm Adreno and Imagination PowerVR drivers while Adreno
    // GPUs (except Adreno 750) run through OpenCL.
    final gpuLayers = await _ggufGpuLayers();
    final gpuBackends = <GpuBackend?>[
      if (_isAndroid) GpuBackend.vulkan else null,
      if (_isAndroid) GpuBackend.opencl,
    ];
    for (final backend in gpuBackends) {
      try {
        final engine = await _openEngine(
          tier: tier,
          modelPath: modelPath,
          projectorPath: projectorPath,
          device: ComputeDevice.gpu,
          preferredBackend: backend,
          gpuLayers: gpuLayers,
        );
        _adopt(
          engine,
          tier,
          device: LocalModelDevice.gpu,
          fellBackToCpu: false,
          fellBackFromNpu: false,
        );
        await _syncActiveDevice(engine, allowGpuFallback: false);
        return;
      } catch (_) {
        // No usable GPU backend or the driver refused it; try the next path.
      }
    }
    try {
      final engine = await _openEngine(
        tier: tier,
        modelPath: modelPath,
        projectorPath: projectorPath,
        device: ComputeDevice.cpu,
      );
      _adopt(
        engine,
        tier,
        device: LocalModelDevice.cpu,
        fellBackToCpu: true,
        fellBackFromNpu: false,
      );
      await _syncActiveDevice(engine, allowGpuFallback: false);
    } catch (error) {
      throw LocalModelException(_describeLoadError(error, loraPath: _loraPath));
    }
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
    final loadedEngine = _engine;
    if (loadedEngine == null) {
      throw LocalModelException('本地模型尚未加载');
    }
    var engine = loadedEngine;
    String raw;
    var retries = 0;
    while (true) {
      final deviceAtStart = _activeDevice;
      try {
        raw = await _runCompletion(
          engine,
          messages: messages,
          maxTokens: maxTokens,
          temperature: temperature,
          jsonMode: jsonMode,
          onProgress: onProgress,
        );
        if (raw.trim().isEmpty && _canFallbackFrom(deviceAtStart)) {
          // An empty accelerator reply is treated like a decode failure.
          throw const _GpuDecodeFailure();
        }
        break;
      } on LocalModelException {
        rethrow;
      } catch (error) {
        if (!_canFallbackFrom(deviceAtStart) || retries >= 2) {
          throw LocalModelException(_describeInferenceError(error));
        }
        retries++;
        // The accelerator initialized but failed during decoding (driver,
        // shader, NPU turn or VRAM fault). Reload on the next device and
        // retry the same request.
        try {
          await _reloadOnFallback(fromDevice: deviceAtStart);
          engine = _engine!;
        } on LocalModelException {
          rethrow;
        } catch (reloadError) {
          throw LocalModelException(_describeInferenceError(reloadError));
        }
      }
    }
    final text = raw.trim();
    if (text.isEmpty) {
      throw LocalModelException('本地模型没有返回内容，请重试');
    }
    return text;
  }

  bool _canFallbackFrom(LocalModelDevice? device) {
    if (_accelerator == LocalModelAccelerator.cpu) return false;
    if (device == LocalModelDevice.npu) return true;
    if (device == LocalModelDevice.gpu) {
      // GGUF reloads on CPU after a GPU decode fault. LiteRT-LM keeps its
      // GPU result unless it had already fallen back from NPU.
      return !_isLiteRtLm || _accelerator == LocalModelAccelerator.npu;
    }
    return false;
  }

  Future<String> _runCompletion(
    LocalInferenceEngine engine, {
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    required double temperature,
    required bool jsonMode,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    // llamadart's native JSON-schema provider is qualified only for canonical
    // Qwen3 templates on macOS arm64 CPU, and LiteRT-LM has no GBNF grammar
    // support; sending `responseFormat` on Android (or a qwen3.5 filename)
    // throws before generation. Prompts already require raw JSON, so let
    // LiteRT-LM answer best-effort JSON while llama.cpp keeps strict grammar
    // constraints.
    final engineJsonMode = jsonMode && !_isLiteRtLm;
    final hasImage = messages.any((m) => m.imagePath != null);
    onProgress?.call(
      RecognitionProgress(
        stage: hasImage
            ? RecognitionStage.encodingVision
            : RecognitionStage.analyzingText,
        maxTokens: maxTokens,
      ),
    );
    try {
      return await engine.complete(
        messages: messages,
        maxTokens: maxTokens,
        temperature: temperature,
        jsonMode: engineJsonMode,
        onProgress: onProgress,
      );
    } finally {
      if (_isLiteRtLm) {
        // First LiteRT-LM generation materializes the engine, including a
        // possible GPU -> CPU fallback reported by the runtime. Sync even when
        // generation fails so a fallback is not misreported as still on GPU.
        await _syncActiveDevice(
          engine,
          allowGpuFallback: _accelerator != LocalModelAccelerator.cpu,
        );
      }
    }
  }

  Future<LocalInferenceEngine> _openEngine({
    required LocalModelTier tier,
    required String modelPath,
    required String? projectorPath,
    required ComputeDevice device,
    GpuBackend? preferredBackend,
    int? gpuLayers,
    String? npuDispatchDir,
  }) async {
    final engine = _engineFactory();
    final threads = _threadCount();
    final batchThreads = _batchThreadCount(threads);
    try {
      // Only llama.cpp takes custom GGUF LoRA adapters here; LiteRT-LM bundles
      // already merge their fine-tune and reject non-default runtime LoRAs.
      final loras = !_isLiteRtLm && _loraPath != null
          ? [
              LoraAdapterConfig.source(
                ModelSource.path(_loraPath!),
                scale: _loraScale,
              ),
            ]
          : const <LoraAdapterConfig>[];
      await engine.load(
        model: LlamaModel(
          ModelSource.path(modelPath),
          projector: projectorPath == null
              ? null
              : ModelSource.path(projectorPath),
        ),
        params: _isLiteRtLm
            ? LiteRtLmModelParams(
                contextSize: tier.contextSize,
                device: device,
                numberOfThreads: threads,
                dispatchLibDir: device == ComputeDevice.npu
                    ? npuDispatchDir
                    : null,
              )
            : LlamaCppModelParams(
                contextSize: tier.contextSize,
                device: device,
                preferredBackend: preferredBackend ?? GpuBackend.auto,
                gpuLayers: gpuLayers ?? ModelParams.maxGpuLayers,
                numberOfThreads: threads,
                numberOfThreadsBatch: batchThreads,
                loras: loras,
              ),
      );
      return engine;
    } catch (_) {
      try {
        await engine.dispose();
      } catch (_) {
        // Keep the original load failure.
      }
      rethrow;
    }
  }

  Future<int?> _ggufGpuLayers() async {
    if (_performanceMode != LocalModelPerformanceMode.balanced || _isLiteRtLm) {
      return null;
    }
    final modelPath = _modelPath;
    if (modelPath == null) return null;
    int? blockCount;
    try {
      blockCount = await _blockCountReader(modelPath);
    } catch (_) {
      blockCount = null;
    }
    return balancedGpuLayers(blockCount);
  }

  Future<void> _reloadOnFallback({
    required LocalModelDevice? fromDevice,
  }) async {
    final tier = _tier;
    final modelPath = _modelPath;
    if (tier == null || modelPath == null) {
      throw LocalModelException('本地模型尚未加载');
    }
    final accelerator = _accelerator;
    final performanceMode = _performanceMode;
    final npuDispatchDir = _npuDispatchDir;
    final projectorPath = _projectorPath;
    final loraPath = _loraPath;
    final loraScale = _loraScale;
    final liteRt = _isLiteRtLm;
    final alreadyFromNpu = _fellBackFromNpu;
    await unload();
    _accelerator = accelerator;
    _performanceMode = performanceMode;
    _npuDispatchDir = npuDispatchDir;
    _modelPath = modelPath;
    _projectorPath = projectorPath;
    _loraPath = loraPath;
    _loraScale = loraScale;
    _isLiteRtLm = liteRt;
    final fromNpu = accelerator == LocalModelAccelerator.npu && liteRt;

    if (fromDevice == LocalModelDevice.npu) {
      // The NPU admitted the bundle but failed the turn: try LiteRT-LM's GPU
      // delegate first, then the CPU.
      try {
        final engine = await _openEngine(
          tier: tier,
          modelPath: modelPath,
          projectorPath: projectorPath,
          device: ComputeDevice.auto,
        );
        _adopt(
          engine,
          tier,
          device: null,
          fellBackToCpu: false,
          fellBackFromNpu: true,
        );
        await _syncActiveDevice(engine, allowGpuFallback: true);
        return;
      } catch (_) {
        // The GPU delegate also failed; fall through to CPU.
      }
    }

    final engine = await _openEngine(
      tier: tier,
      modelPath: modelPath,
      projectorPath: projectorPath,
      device: ComputeDevice.cpu,
    );
    _adopt(
      engine,
      tier,
      device: LocalModelDevice.cpu,
      fellBackToCpu: true,
      fellBackFromNpu: fromNpu || alreadyFromNpu,
    );
    await _syncActiveDevice(engine, allowGpuFallback: false);
  }

  Future<void> _discardEngine() async {
    final engine = _engine;
    _engine = null;
    _tier = null;
    _activeDevice = null;
    _fellBackToCpu = false;
    _fellBackFromNpu = false;
    if (engine == null) return;
    try {
      engine.cancelGeneration();
    } catch (_) {
      // Nothing to cancel on an unused engine.
    }
    try {
      await engine.dispose();
    } catch (_) {
      // Discarding an unadmitted engine is best-effort.
    }
  }

  void _adopt(
    LocalInferenceEngine engine,
    LocalModelTier tier, {
    required LocalModelDevice? device,
    required bool fellBackToCpu,
    required bool fellBackFromNpu,
  }) {
    _engine = engine;
    _tier = tier;
    _activeDevice = device;
    _fellBackToCpu = fellBackToCpu;
    _fellBackFromNpu = fellBackFromNpu;
  }

  Future<void> _syncActiveDevice(
    LocalInferenceEngine engine, {
    required bool allowGpuFallback,
  }) async {
    try {
      final report = await engine.loadReport();
      if (report == null) return;
      _activeDevice = report.device;
      if (report.device != LocalModelDevice.cpu) {
        _fellBackToCpu = false;
      } else if (allowGpuFallback && report.fellBackFromGpu) {
        _fellBackToCpu = true;
      }
      if (_accelerator == LocalModelAccelerator.npu && _isLiteRtLm) {
        _fellBackFromNpu = _activeDevice != LocalModelDevice.npu;
      }
    } catch (_) {
      // The load report is diagnostic only; keep the requested-device guess.
    }
  }

  @override
  Future<bool> updateLora({
    String? loraPath,
    double loraScale = LocalModelCatalog.loraDefaultScale,
  }) async {
    final previousPath = _loraPath;
    _loraPath = loraPath;
    _loraScale = loraScale;
    final engine = _engine;
    final tier = _tier;
    if (engine == null) return true;
    if (_isLiteRtLm || tier == null || !tier.supportsCustomLora) return false;
    try {
      await engine.updateLora(loraPath: loraPath, loraScale: loraScale);
      return true;
    } catch (_) {
      // Hot-swap failed (backend refusal or adapter mismatch): reload the base
      // model cleanly so the stored LoRA configuration still applies.
      try {
        final nextPath = _loraPath;
        final nextScale = _loraScale;
        await load(
          tier: tier,
          modelPath: _modelPath!,
          projectorPath: _projectorPath,
          accelerator: _accelerator,
          npuDispatchDir: _npuDispatchDir,
          performanceMode: _performanceMode,
          loraPath: nextPath,
          loraScale: nextScale,
        );
        return false;
      } catch (_) {
        _loraPath = previousPath;
        rethrow;
      }
    }
  }

  @override
  Future<void> unload() async {
    final engine = _engine;
    _engine = null;
    _tier = null;
    _activeDevice = null;
    _fellBackToCpu = false;
    _fellBackFromNpu = false;
    _accelerator = LocalModelAccelerator.auto;
    _performanceMode = LocalModelPerformanceMode.balanced;
    _npuDispatchDir = null;
    _modelPath = null;
    _projectorPath = null;
    _loraPath = null;
    _loraScale = LocalModelCatalog.loraDefaultScale;
    _isLiteRtLm = false;
    if (engine == null) return;
    try {
      engine.cancelGeneration();
    } catch (_) {
      // A disposed engine has nothing to cancel.
    }
    try {
      await engine.dispose();
    } catch (_) {
      // Unloading is best-effort; the next load starts from a fresh engine.
    }
  }

  @override
  Future<void> dispose() => unload();

  static bool _looksLikeLiteRtLm(String path) =>
      path.toLowerCase().endsWith('.litertlm');

  int _threadCount() {
    final cores = processorCount ?? Platform.numberOfProcessors;
    if (_performanceMode == LocalModelPerformanceMode.performance) {
      if (cores <= 2) return 2;
      if (cores >= 8) return 6;
      return 4;
    }
    // Balanced: leave at least half of the cores for the UI and input.
    if (cores <= 2) return 1;
    final half = cores ~/ 2;
    return half > 4 ? 4 : half;
  }

  int _batchThreadCount(int threads) =>
      _performanceMode == LocalModelPerformanceMode.balanced
      ? (threads <= 1 ? 1 : threads ~/ 2)
      : threads;

  static String _describeLoadError(Object error, {String? loraPath}) {
    final raw = error is LlamaException ? error.message : error.toString();
    return _friendlyError('加载本地模型失败', raw, loraPath: loraPath);
  }

  static String _describeInferenceError(Object error) {
    final raw = error is LlamaException ? error.message : error.toString();
    return _friendlyError('本地模型推理失败', raw);
  }

  static String _friendlyError(String prefix, String raw, {String? loraPath}) {
    final lower = raw.toLowerCase();
    final mentionsLora =
        loraPath != null &&
        (lower.contains('lora') ||
            lower.contains('adapter') ||
            raw.contains(loraPath));
    if (mentionsLora &&
        (lower.contains('no such file') || lower.contains('not found'))) {
      return 'LoRA 适配器文件缺失，请重新导入';
    }
    if (mentionsLora) {
      final detail = raw.length > 160 ? '${raw.substring(0, 160)}…' : raw;
      return 'LoRA 适配器加载失败，请确认它基于同一 2B 基座导出（$detail）';
    }
    if (lower.contains('out of memory') ||
        lower.contains('failed to allocate') ||
        lower.contains('cannot allocate') ||
        lower.contains('bad_alloc') ||
        lower.contains('enomem')) {
      return '本地模型内存不足，请关闭其他应用，或切换到 0.8B 极速档';
    }
    if (lower.contains('no such file') || lower.contains('not found')) {
      return '本地模型文件缺失或损坏，请重新下载';
    }
    final detail = raw.length > 160 ? '${raw.substring(0, 160)}…' : raw;
    return '$prefix：$detail';
  }
}

/// Internal signal that the GPU path produced no usable output.
class _GpuDecodeFailure implements Exception {
  const _GpuDecodeFailure();
}

/// Adapter that binds [LocalInferenceEngine] to a `llamadart` [LlamaEngine].
class _LlamaEngineAdapter implements LocalInferenceEngine {
  final LlamaEngine _engine = LlamaEngine(LlamaBackend());

  @override
  Future<void> load({required LlamaModel model, required ModelParams params}) {
    return _engine.setModel(
      model,
      params: params,
      download: ModelLoadOptions.defaults,
    );
  }

  @override
  Future<String> complete({
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    required double temperature,
    required bool jsonMode,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    final chat = <LlamaChatMessage>[
      for (final message in messages) _toLlamaMessage(message),
    ];
    final params = GenerationParams(
      maxTokens: maxTokens,
      temp: temperature,
      topK: 20,
      topP: 0.8,
      penalty: 1.05,
    );
    // Qwen3.5 templates only open a think block when enableThinking is true;
    // keep it false so recognition streams JSON directly.
    final responseFormat = jsonMode ? const {'type': 'json_object'} : null;
    if (onProgress == null) {
      final completion = await _engine.complete(
        chat,
        params: params,
        enableThinking: false,
        responseFormat: responseFormat,
      );
      return completion.text;
    }
    final buffer = StringBuffer();
    var count = 0;
    var lastReportMs = 0;
    await for (final c in _engine.create(
      chat,
      params: params,
      enableThinking: false,
      responseFormat: responseFormat,
    )) {
      final piece = c.text;
      if (piece.isEmpty) continue;
      buffer.write(piece);
      count++;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (count == 1 || now - lastReportMs >= 120) {
        lastReportMs = now;
        onProgress(
          RecognitionProgress(
            stage: RecognitionStage.generating,
            generatedTokens: count,
            maxTokens: maxTokens,
          ),
        );
      }
    }
    return buffer.toString();
  }

  @override
  Future<void> updateLora({String? loraPath, required double loraScale}) async {
    // Single-slot external LoRA: clearLoras also resets llamadart's tracked
    // adapter locations, so replacing or changing scale cannot double-apply.
    await _engine.clearLoras();
    if (loraPath != null && loraPath.isNotEmpty) {
      await _engine.setLoraSource(ModelSource.path(loraPath), scale: loraScale);
    }
  }

  @override
  Future<LocalEngineReport?> loadReport() async {
    final report = await _engine.getLoadReport();
    if (report == null) return null;
    final device = switch (report.device) {
      ComputeDevice.gpu => LocalModelDevice.gpu,
      ComputeDevice.npu => LocalModelDevice.npu,
      _ => LocalModelDevice.cpu,
    };
    final fellBack = report.adjustments.any(
      (adjustment) =>
          adjustment.kind == LlamaLoadAdjustmentKind.gpuEngineFallback,
    );
    return LocalEngineReport(device: device, fellBackFromGpu: fellBack);
  }

  @override
  void cancelGeneration() => _engine.cancelGeneration();

  @override
  Future<void> dispose() => _engine.dispose();

  static LlamaChatMessage _toLlamaMessage(LocalPromptMessage message) {
    final role = switch (message.role) {
      LocalChatRole.system => LlamaChatRole.system,
      LocalChatRole.user => LlamaChatRole.user,
      LocalChatRole.assistant => LlamaChatRole.assistant,
    };
    final imagePath = message.imagePath;
    if (imagePath == null) {
      return LlamaChatMessage.fromText(role: role, text: message.text);
    }
    return LlamaChatMessage.withContent(
      role: role,
      content: [
        LlamaTextContent(message.text),
        LlamaImageContent(path: imagePath),
      ],
    );
  }
}
