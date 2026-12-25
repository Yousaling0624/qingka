import 'dart:io';

import 'package:llamadart/llamadart.dart';

import '../models/local_model.dart';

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

  Future<void> load({
    required LocalModelTier tier,
    required String modelPath,
    String? projectorPath,
    LocalModelAccelerator accelerator = LocalModelAccelerator.auto,
    String? loraPath,
    double loraScale = LocalModelCatalog.loraDefaultScale,
  });

  Future<String> complete({
    required LocalModelTier tier,
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    required double temperature,
    required bool jsonMode,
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
  });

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
/// [LocalModelAccelerator.cpu] skips GPU paths entirely.
///
/// Thinking stays disabled for every tier: the 0.8B tier is explicitly
/// non-thinking, and the 2B tiers get faster, more stable JSON for
/// recognition when they answer directly. Recognition prompts are short, so a
/// compact context keeps memory bounded on phones.
class LlamaLocalRuntime implements LocalModelRuntime {
  LlamaLocalRuntime({
    LocalInferenceEngine Function()? engineFactory,
    bool? isAndroid,
  }) : _engineFactory = engineFactory ?? _LlamaEngineAdapter.new,
       _isAndroid = isAndroid ?? Platform.isAndroid;

  final LocalInferenceEngine Function() _engineFactory;

  /// Whether the GGUF GPU path should also try llama.cpp's OpenCL backend.
  /// Android's Qualcomm/Imagination Vulkan drivers are refused by llamadart,
  /// and Adreno GPUs run through OpenCL instead (except Adreno 750).
  final bool _isAndroid;

  LocalInferenceEngine? _engine;
  LocalModelTier? _tier;
  LocalModelDevice? _activeDevice;
  bool _fellBackToCpu = false;

  LocalModelAccelerator _accelerator = LocalModelAccelerator.auto;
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
  Future<void> load({
    required LocalModelTier tier,
    required String modelPath,
    String? projectorPath,
    LocalModelAccelerator accelerator = LocalModelAccelerator.auto,
    String? loraPath,
    double loraScale = LocalModelCatalog.loraDefaultScale,
  }) async {
    await unload();
    _accelerator = accelerator;
    _modelPath = modelPath;
    _projectorPath = projectorPath;
    _loraPath = loraPath;
    _loraScale = loraScale;
    _isLiteRtLm = _looksLikeLiteRtLm(modelPath);
    final threads = _threadCount();

    if (accelerator == LocalModelAccelerator.cpu) {
      try {
        final engine = await _openEngine(
          tier: tier,
          modelPath: modelPath,
          projectorPath: projectorPath,
          device: ComputeDevice.cpu,
          threads: threads,
        );
        _adopt(engine, tier, device: LocalModelDevice.cpu, fellBack: false);
        await _syncActiveDevice(engine, allowGpuFallback: false);
      } catch (error) {
        throw LocalModelException(
          _describeLoadError(error, loraPath: _loraPath),
        );
      }
      return;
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
          threads: threads,
        );
        _adopt(engine, tier, device: null, fellBack: false);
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
          threads: threads,
          preferredBackend: backend,
        );
        _adopt(engine, tier, device: LocalModelDevice.gpu, fellBack: false);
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
        threads: threads,
      );
      _adopt(engine, tier, device: LocalModelDevice.cpu, fellBack: true);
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
  }) async {
    final engine = _engine;
    if (engine == null) {
      throw LocalModelException('本地模型尚未加载');
    }
    String raw;
    try {
      raw = await _runCompletion(
        engine,
        messages: messages,
        maxTokens: maxTokens,
        temperature: temperature,
        jsonMode: jsonMode,
      );
      if (raw.trim().isEmpty && _canRetryOnCpu) {
        // An empty GPU reply is treated like a decode failure.
        throw const _GpuDecodeFailure();
      }
    } on LocalModelException {
      rethrow;
    } catch (error) {
      if (!_canRetryOnCpu) {
        throw LocalModelException(_describeInferenceError(error));
      }
      // The GPU initialized but failed during decoding (driver, shader or
      // VRAM fault). Reload on the CPU once and retry the same request.
      try {
        await _reloadGgufOnCpu();
        raw = await _runCompletion(
          _engine!,
          messages: messages,
          maxTokens: maxTokens,
          temperature: temperature,
          jsonMode: jsonMode,
        );
      } on LocalModelException {
        rethrow;
      } catch (retryError) {
        throw LocalModelException(_describeInferenceError(retryError));
      }
    }
    final text = raw.trim();
    if (text.isEmpty) {
      throw LocalModelException('本地模型没有返回内容，请重试');
    }
    return text;
  }

  bool get _canRetryOnCpu =>
      !_isLiteRtLm &&
      _accelerator == LocalModelAccelerator.auto &&
      _activeDevice == LocalModelDevice.gpu;

  Future<String> _runCompletion(
    LocalInferenceEngine engine, {
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    required double temperature,
    required bool jsonMode,
  }) async {
    // llamadart's native JSON-schema provider is qualified only for canonical
    // Qwen3 templates on macOS arm64 CPU, and LiteRT-LM has no GBNF grammar
    // support; sending `responseFormat` on Android (or a qwen3.5 filename)
    // throws before generation. Prompts already require raw JSON, so let
    // LiteRT-LM answer best-effort JSON while llama.cpp keeps strict grammar
    // constraints.
    final engineJsonMode = jsonMode && !_isLiteRtLm;
    try {
      return await engine.complete(
        messages: messages,
        maxTokens: maxTokens,
        temperature: temperature,
        jsonMode: engineJsonMode,
      );
    } finally {
      if (_isLiteRtLm) {
        // First LiteRT-LM generation materializes the engine, including a
        // possible GPU -> CPU fallback reported by the runtime. Sync even when
        // generation fails so a fallback is not misreported as still on GPU.
        await _syncActiveDevice(
          engine,
          allowGpuFallback: _accelerator == LocalModelAccelerator.auto,
        );
      }
    }
  }

  Future<LocalInferenceEngine> _openEngine({
    required LocalModelTier tier,
    required String modelPath,
    required String? projectorPath,
    required ComputeDevice device,
    required int threads,
    GpuBackend? preferredBackend,
  }) async {
    final engine = _engineFactory();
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
              )
            : LlamaCppModelParams(
                contextSize: tier.contextSize,
                device: device,
                preferredBackend: preferredBackend ?? GpuBackend.auto,
                numberOfThreads: threads,
                numberOfThreadsBatch: threads,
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

  Future<void> _reloadGgufOnCpu() async {
    final tier = _tier;
    final modelPath = _modelPath;
    if (tier == null || modelPath == null) {
      throw LocalModelException('本地模型尚未加载');
    }
    final projectorPath = _projectorPath;
    final loraPath = _loraPath;
    final loraScale = _loraScale;
    await unload();
    _accelerator = LocalModelAccelerator.auto;
    _modelPath = modelPath;
    _projectorPath = projectorPath;
    _loraPath = loraPath;
    _loraScale = loraScale;
    _isLiteRtLm = false;
    final engine = await _openEngine(
      tier: tier,
      modelPath: modelPath,
      projectorPath: projectorPath,
      device: ComputeDevice.cpu,
      threads: _threadCount(),
    );
    _adopt(engine, tier, device: LocalModelDevice.cpu, fellBack: true);
  }

  void _adopt(
    LocalInferenceEngine engine,
    LocalModelTier tier, {
    required LocalModelDevice? device,
    required bool fellBack,
  }) {
    _engine = engine;
    _tier = tier;
    _activeDevice = device;
    _fellBackToCpu = fellBack;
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
    } catch (_) {
      // The load report is diagnostic only; keep the requested-device guess.
    }
  }

  @override
  Future<void> unload() async {
    final engine = _engine;
    _engine = null;
    _tier = null;
    _activeDevice = null;
    _fellBackToCpu = false;
    _accelerator = LocalModelAccelerator.auto;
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

  static int _threadCount() {
    final cores = Platform.numberOfProcessors;
    if (cores <= 2) return 2;
    if (cores >= 8) return 6;
    return 4;
  }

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
  }) async {
    final chat = <LlamaChatMessage>[
      for (final message in messages) _toLlamaMessage(message),
    ];
    final completion = await _engine.complete(
      chat,
      params: GenerationParams(
        maxTokens: maxTokens,
        temp: temperature,
        topK: 20,
        topP: 0.8,
        penalty: 1.05,
      ),
      // Qwen3.5 templates only open a think block when this is true. Keep it
      // off for all tiers so recognition returns JSON directly.
      enableThinking: false,
      responseFormat: jsonMode ? const {'type': 'json_object'} : null,
    );
    return completion.text;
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
