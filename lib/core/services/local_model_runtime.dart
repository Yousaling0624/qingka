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

  Future<void> load({
    required LocalModelTier tier,
    required String modelPath,
    String? projectorPath,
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

/// llama.cpp GGUF runtime backed by `llamadart`.
///
/// Both tiers always run on CPU with thinking disabled: the 0.8B tier is
/// explicitly non-thinking, and the 2B tier gets much faster, more stable JSON
/// for recognition when it answers directly. Recognition prompts are short,
/// so a compact context keeps RAM bounded on phones.
class LlamaLocalRuntime implements LocalModelRuntime {
  LlamaEngine? _engine;
  LocalModelTier? _tier;

  @override
  bool get isLoaded => _engine != null;

  @override
  LocalModelTier? get loadedTier => _tier;

  @override
  Future<void> load({
    required LocalModelTier tier,
    required String modelPath,
    String? projectorPath,
  }) async {
    await unload();
    final threads = _threadCount();
    final engine = LlamaEngine(LlamaBackend());
    try {
      await engine.setModel(
        LlamaModel(
          ModelSource.path(modelPath),
          projector: projectorPath == null
              ? null
              : ModelSource.path(projectorPath),
        ),
        params: ModelParams(
          contextSize: tier.contextSize,
          device: ComputeDevice.cpu,
          numberOfThreads: threads,
          numberOfThreadsBatch: threads,
        ),
        download: ModelLoadOptions.defaults,
      );
      _engine = engine;
      _tier = tier;
    } catch (error) {
      try {
        await engine.dispose();
      } catch (_) {
        // Keep the original load failure.
      }
      throw LocalModelException(_describeLoadError(error));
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
    final chat = <LlamaChatMessage>[
      for (final message in messages) _toLlamaMessage(message),
    ];
    try {
      final completion = await engine.complete(
        chat,
        params: GenerationParams(
          maxTokens: maxTokens,
          temp: temperature,
          topK: 20,
          topP: 0.8,
          penalty: 1.05,
        ),
        // Qwen3.5 templates only open a think block when this is true. Keep it
        // off for both tiers so recognition returns JSON directly.
        enableThinking: false,
        responseFormat: jsonMode ? const {'type': 'json_object'} : null,
      );
      final text = completion.text.trim();
      if (text.isEmpty) {
        throw LocalModelException('本地模型没有返回内容，请重试');
      }
      return text;
    } on LocalModelException {
      rethrow;
    } catch (error) {
      throw LocalModelException(_describeInferenceError(error));
    }
  }

  @override
  Future<void> unload() async {
    final engine = _engine;
    _engine = null;
    _tier = null;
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

  int _threadCount() {
    final cores = Platform.numberOfProcessors;
    if (cores <= 2) return 2;
    if (cores >= 8) return 6;
    return 4;
  }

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

  static String _describeLoadError(Object error) {
    final raw = error is LlamaException ? error.message : error.toString();
    return _friendlyError('加载本地模型失败', raw);
  }

  static String _describeInferenceError(Object error) {
    final raw = error is LlamaException ? error.message : error.toString();
    return _friendlyError('本地模型推理失败', raw);
  }

  static String _friendlyError(String prefix, String raw) {
    final lower = raw.toLowerCase();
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
