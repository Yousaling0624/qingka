import 'package:flutter_test/flutter_test.dart';
import 'package:llamadart/llamadart.dart'
    show
        ComputeDevice,
        GpuBackend,
        LlamaCppModelParams,
        LlamaModel,
        LiteRtLmModelParams,
        ModelParams;
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/models/recognition_progress.dart';
import 'package:qingka/core/services/local_model_runtime.dart';

class _FakeEngine implements LocalInferenceEngine {
  _FakeEngine({
    Map<ComputeDevice, Object>? loadFailures,
    Map<GpuBackend?, Object>? backendFailures,
    this.reportAfterLoad,
    this.reportAfterComplete,
    this.completeFailures = 0,
    this.emptyCompletions = 0,
    this.failingCompletionsAfterReport = 0,
  }) : loadFailures = loadFailures ?? const {},
       backendFailures = backendFailures ?? const {};

  final Map<ComputeDevice, Object> loadFailures;
  final Map<GpuBackend?, Object> backendFailures;
  final LocalEngineReport? reportAfterLoad;
  final LocalEngineReport? reportAfterComplete;
  int completeFailures;
  int emptyCompletions;
  int failingCompletionsAfterReport;

  final List<ModelParams> loadParams = [];
  final List<String> completedPrompts = [];
  final List<bool> jsonModes = [];
  bool disposed = false;
  bool cancelled = false;
  LocalEngineReport? _report;

  @override
  Future<void> load({
    required LlamaModel model,
    required ModelParams params,
  }) async {
    loadParams.add(params);
    final backend = params is LlamaCppModelParams
        ? params.preferredBackend
        : null;
    final failure = backendFailures[backend] ?? loadFailures[params.device];
    if (failure != null) throw failure;
    _report = reportAfterLoad;
  }

  @override
  Future<String> complete({
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    required double temperature,
    required bool jsonMode,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    completedPrompts.add(messages.map((message) => message.text).join('|'));
    jsonModes.add(jsonMode);
    if (completeFailures > 0) {
      completeFailures--;
      throw Exception('decode exploded');
    }
    if (emptyCompletions > 0) {
      emptyCompletions--;
      return '   ';
    }
    final next = reportAfterComplete;
    if (next != null) _report = next;
    if (failingCompletionsAfterReport > 0) {
      failingCompletionsAfterReport--;
      throw Exception('decode exploded after report');
    }
    return ' {"ok":true} ';
  }

  bool hotLoraSupported = false;
  Object? loraUpdateError;
  final List<({String? loraPath, double loraScale})> loraUpdates = [];

  @override
  Future<LocalEngineReport?> loadReport() async => _report;

  @override
  Future<void> updateLora({String? loraPath, required double loraScale}) async {
    if (loraUpdateError != null) throw loraUpdateError!;
    if (!hotLoraSupported) {
      throw Exception('LoRA hot-swap unsupported on fake backend');
    }
    loraUpdates.add((loraPath: loraPath, loraScale: loraScale));
  }

  @override
  void cancelGeneration() {
    cancelled = true;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

const _messages = [LocalPromptMessage.user('一碗米饭')];

void main() {
  group('LlamaLocalRuntime device selection', () {
    test('auto GGUF tries GPU and falls back to CPU when GPU fails', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        engineFactory: () {
          final engine = engines.isEmpty
              ? _FakeEngine(
                  loadFailures: {
                    ComputeDevice.gpu: Exception('vulkan refused'),
                  },
                )
              : _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.cpu,
                  ),
                );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
        projectorPath: '/models/mmproj-F16.gguf',
      );

      expect(engines, hasLength(2));
      expect(engines[0].loadParams.single, isA<LlamaCppModelParams>());
      expect(engines[0].loadParams.single.device, ComputeDevice.gpu);
      expect(
        (engines[0].loadParams.single as LlamaCppModelParams).preferredBackend,
        GpuBackend.auto,
      );
      expect(engines[0].disposed, isTrue);
      expect(engines[1].loadParams.single.device, ComputeDevice.cpu);
      expect(runtime.isLoaded, isTrue);
      expect(runtime.activeDevice, LocalModelDevice.cpu);
      expect(runtime.fellBackToCpu, isTrue);
    });

    test('Android GGUF tries Vulkan then OpenCL before CPU', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        isAndroid: true,
        engineFactory: () {
          final engine = engines.isEmpty
              ? _FakeEngine(
                  backendFailures: {
                    GpuBackend.vulkan: Exception('vulkan refused'),
                  },
                )
              : _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.gpu,
                  ),
                );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
      );

      expect(engines, hasLength(2));
      final vulkan = engines[0].loadParams.single as LlamaCppModelParams;
      expect(vulkan.device, ComputeDevice.gpu);
      expect(vulkan.preferredBackend, GpuBackend.vulkan);
      expect(engines[0].disposed, isTrue);
      final opencl = engines[1].loadParams.single as LlamaCppModelParams;
      expect(opencl.device, ComputeDevice.gpu);
      expect(opencl.preferredBackend, GpuBackend.opencl);
      expect(runtime.activeDevice, LocalModelDevice.gpu);
      expect(runtime.fellBackToCpu, isFalse);
    });

    test(
      'Android GGUF falls back to CPU when Vulkan and OpenCL fail',
      () async {
        final engines = <_FakeEngine>[];
        final runtime = LlamaLocalRuntime(
          isAndroid: true,
          engineFactory: () {
            final engine = engines.length < 2
                ? _FakeEngine(
                    backendFailures: {
                      (engines.isEmpty ? GpuBackend.vulkan : GpuBackend.opencl):
                          Exception('gpu refused'),
                    },
                  )
                : _FakeEngine(
                    reportAfterLoad: const LocalEngineReport(
                      device: LocalModelDevice.cpu,
                    ),
                  );
            engines.add(engine);
            return engine;
          },
        );

        await runtime.load(
          tier: LocalModelTier.standard,
          modelPath: '/models/Qwen3.5-2B.gguf',
        );

        expect(engines, hasLength(3));
        expect(engines[2].loadParams.single.device, ComputeDevice.cpu);
        expect(runtime.activeDevice, LocalModelDevice.cpu);
        expect(runtime.fellBackToCpu, isTrue);
      },
    );

    test('non-Android GGUF does not try OpenCL', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        isAndroid: false,
        engineFactory: () {
          final engine = engines.isEmpty
              ? _FakeEngine(
                  loadFailures: {
                    ComputeDevice.gpu: Exception('metal unavailable'),
                  },
                )
              : _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.cpu,
                  ),
                );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
      );

      expect(engines, hasLength(2));
      expect(engines[1].loadParams.single.device, ComputeDevice.cpu);
      expect(runtime.fellBackToCpu, isTrue);
    });

    test('auto GGUF stays on GPU when the GPU load succeeds', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        engineFactory: () {
          final engine = _FakeEngine(
            reportAfterLoad: const LocalEngineReport(
              device: LocalModelDevice.gpu,
            ),
          );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
      );

      expect(engines, hasLength(1));
      expect(engines.single.loadParams.single, isA<LlamaCppModelParams>());
      expect(engines.single.loadParams.single.device, ComputeDevice.gpu);
      expect(runtime.activeDevice, LocalModelDevice.gpu);
      expect(runtime.fellBackToCpu, isFalse);
    });

    test('cpu-only skips the GPU backend', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        engineFactory: () {
          final engine = _FakeEngine(
            reportAfterLoad: const LocalEngineReport(
              device: LocalModelDevice.cpu,
            ),
          );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
        accelerator: LocalModelAccelerator.cpu,
      );

      expect(engines, hasLength(1));
      expect(engines.single.loadParams.single.device, ComputeDevice.cpu);
      expect(runtime.activeDevice, LocalModelDevice.cpu);
      expect(runtime.fellBackToCpu, isFalse);
    });

    test('GPU decode failure reloads on CPU and retries the request', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        engineFactory: () {
          final engine = engines.isEmpty
              ? _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.gpu,
                  ),
                  completeFailures: 1,
                )
              : _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.cpu,
                  ),
                );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
      );
      expect(runtime.activeDevice, LocalModelDevice.gpu);

      final reply = await runtime.complete(
        tier: LocalModelTier.standard,
        messages: _messages,
        maxTokens: 20,
        temperature: 0.1,
        jsonMode: true,
      );

      expect(reply, '{"ok":true}');
      expect(engines, hasLength(2));
      expect(engines[0].disposed, isTrue);
      expect(engines[1].loadParams.single.device, ComputeDevice.cpu);
      expect(engines[1].completedPrompts, ['一碗米饭']);
      expect(engines[0].jsonModes, [true]);
      expect(engines[1].jsonModes, [true]);
      expect(runtime.activeDevice, LocalModelDevice.cpu);
      expect(runtime.fellBackToCpu, isTrue);
    });

    test('CPU-only decode failure is not retried', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        engineFactory: () {
          final engine = _FakeEngine(completeFailures: 1);
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
        accelerator: LocalModelAccelerator.cpu,
      );

      await expectLater(
        runtime.complete(
          tier: LocalModelTier.standard,
          messages: _messages,
          maxTokens: 20,
          temperature: 0.1,
          jsonMode: true,
        ),
        throwsA(
          isA<LocalModelException>().having(
            (error) => error.message,
            'message',
            contains('decode exploded'),
          ),
        ),
      );
      expect(engines, hasLength(1));
    });

    test('empty GPU reply reloads on CPU and retries the request', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        engineFactory: () {
          final engine = engines.isEmpty
              ? _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.gpu,
                  ),
                  emptyCompletions: 1,
                )
              : _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.cpu,
                  ),
                );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
      );

      final reply = await runtime.complete(
        tier: LocalModelTier.standard,
        messages: _messages,
        maxTokens: 20,
        temperature: 0.1,
        jsonMode: true,
      );

      expect(reply, '{"ok":true}');
      expect(engines, hasLength(2));
      expect(engines[0].disposed, isTrue);
      expect(engines[1].loadParams.single.device, ComputeDevice.cpu);
      expect(runtime.activeDevice, LocalModelDevice.cpu);
      expect(runtime.fellBackToCpu, isTrue);
    });

    test('empty reply on CPU reports no content without retrying', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        engineFactory: () {
          final engine = _FakeEngine(
            reportAfterLoad: const LocalEngineReport(
              device: LocalModelDevice.cpu,
            ),
            emptyCompletions: 1,
          );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
        accelerator: LocalModelAccelerator.cpu,
      );

      await expectLater(
        runtime.complete(
          tier: LocalModelTier.standard,
          messages: _messages,
          maxTokens: 20,
          temperature: 0.1,
          jsonMode: true,
        ),
        throwsA(
          isA<LocalModelException>().having(
            (error) => error.message,
            'message',
            contains('没有返回内容'),
          ),
        ),
      );
      expect(engines, hasLength(1));
    });

    test('reports memory failure when both GPU and CPU loads fail', () async {
      final runtime = LlamaLocalRuntime(
        engineFactory: () => _FakeEngine(
          loadFailures: {
            ComputeDevice.gpu: Exception('vulkan refused'),
            ComputeDevice.cpu: Exception('failed to allocate memory'),
          },
        ),
      );

      await expectLater(
        runtime.load(
          tier: LocalModelTier.standard,
          modelPath: '/models/Qwen3.5-2B.gguf',
        ),
        throwsA(
          isA<LocalModelException>().having(
            (error) => error.message,
            'message',
            contains('内存不足'),
          ),
        ),
      );
      expect(runtime.isLoaded, isFalse);
    });
  });

  group('LlamaLocalRuntime LiteRT-LM', () {
    test(
      'auto .litertlm uses LiteRT params and reports GPU fallback',
      () async {
        final engine = _FakeEngine(
          reportAfterLoad: const LocalEngineReport(
            device: LocalModelDevice.gpu,
          ),
          reportAfterComplete: const LocalEngineReport(
            device: LocalModelDevice.cpu,
            fellBackFromGpu: true,
          ),
        );
        final runtime = LlamaLocalRuntime(engineFactory: () => engine);

        await runtime.load(
          tier: LocalModelTier.custom,
          modelPath: '/models/QingKa-Food-Qwen3.5-2B.litertlm',
        );

        expect(engine.loadParams.single, isA<LiteRtLmModelParams>());
        expect(engine.loadParams.single.device, ComputeDevice.auto);
        expect(runtime.activeDevice, LocalModelDevice.gpu);
        expect(runtime.fellBackToCpu, isFalse);

        final reply = await runtime.complete(
          tier: LocalModelTier.custom,
          messages: _messages,
          maxTokens: 20,
          temperature: 0.1,
          jsonMode: true,
        );

        // First LiteRT-LM generation materializes the engine; report the
        // fallback the runtime performed.
        expect(reply, '{"ok":true}');
        expect(engine.jsonModes, [false]);
        expect(runtime.activeDevice, LocalModelDevice.cpu);
        expect(runtime.fellBackToCpu, isTrue);
      },
    );

    test('LiteRT-LM report syncs when first generation fails', () async {
      final engine = _FakeEngine(
        reportAfterLoad: const LocalEngineReport(device: LocalModelDevice.gpu),
        reportAfterComplete: const LocalEngineReport(
          device: LocalModelDevice.cpu,
          fellBackFromGpu: true,
        ),
        failingCompletionsAfterReport: 1,
      );
      final runtime = LlamaLocalRuntime(engineFactory: () => engine);

      await runtime.load(
        tier: LocalModelTier.custom,
        modelPath: '/models/QingKa-Food-Qwen3.5-2B.litertlm',
      );
      expect(runtime.activeDevice, LocalModelDevice.gpu);

      await expectLater(
        runtime.complete(
          tier: LocalModelTier.custom,
          messages: _messages,
          maxTokens: 20,
          temperature: 0.1,
          jsonMode: true,
        ),
        throwsA(
          isA<LocalModelException>().having(
            (error) => error.message,
            'message',
            contains('decode exploded after report'),
          ),
        ),
      );
      expect(runtime.activeDevice, LocalModelDevice.cpu);
      expect(runtime.fellBackToCpu, isTrue);
    });

    test('LiteRT-LM never requests native JSON grammar', () async {
      final engine = _FakeEngine(
        reportAfterLoad: const LocalEngineReport(device: LocalModelDevice.gpu),
      );
      final runtime = LlamaLocalRuntime(engineFactory: () => engine);

      await runtime.load(
        tier: LocalModelTier.custom,
        modelPath: '/models/QingKa-Food-Qwen3.5-2B.litertlm',
        accelerator: LocalModelAccelerator.cpu,
      );
      await runtime.complete(
        tier: LocalModelTier.custom,
        messages: _messages,
        maxTokens: 20,
        temperature: 0.1,
        jsonMode: true,
      );

      expect(engine.jsonModes, [false]);
    });

    test('cpu-only .litertlm passes CPU explicitly', () async {
      final engine = _FakeEngine(
        reportAfterLoad: const LocalEngineReport(device: LocalModelDevice.cpu),
      );
      final runtime = LlamaLocalRuntime(engineFactory: () => engine);

      await runtime.load(
        tier: LocalModelTier.custom,
        modelPath: '/models/QingKa-Food-Qwen3.5-2B.litertlm',
        accelerator: LocalModelAccelerator.cpu,
      );

      expect(engine.loadParams.single, isA<LiteRtLmModelParams>());
      expect(engine.loadParams.single.device, ComputeDevice.cpu);
      expect(runtime.activeDevice, LocalModelDevice.cpu);
      expect(runtime.fellBackToCpu, isFalse);
    });

    test('auto .litertlm GPU success stays on GPU', () async {
      final engine = _FakeEngine(
        reportAfterLoad: const LocalEngineReport(device: LocalModelDevice.gpu),
        reportAfterComplete: const LocalEngineReport(
          device: LocalModelDevice.gpu,
        ),
      );
      final runtime = LlamaLocalRuntime(engineFactory: () => engine);

      await runtime.load(
        tier: LocalModelTier.custom,
        modelPath: '/models/QingKa-Food-Qwen3.5-2B.litertlm',
      );
      await runtime.complete(
        tier: LocalModelTier.custom,
        messages: _messages,
        maxTokens: 20,
        temperature: 0.1,
        jsonMode: true,
      );

      expect(runtime.activeDevice, LocalModelDevice.gpu);
      expect(runtime.fellBackToCpu, isFalse);
    });
  });

  group('LlamaLocalRuntime custom LoRA', () {
    test('GGUF load passes the adapter path and scale', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        engineFactory: () {
          final engine = _FakeEngine(
            reportAfterLoad: const LocalEngineReport(
              device: LocalModelDevice.gpu,
            ),
          );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
        loraPath: '/lora/food.gguf',
        loraScale: 0.7,
      );

      final params = engines.single.loadParams.single;
      expect(params, isA<LlamaCppModelParams>());
      expect(params.loras, hasLength(1));
      expect(params.loras.single.path, '/lora/food.gguf');
      expect(params.loras.single.scale, 0.7);
    });

    test('GPU load failure falls back to CPU with the same LoRA', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        engineFactory: () {
          final engine = engines.isEmpty
              ? _FakeEngine(
                  loadFailures: {
                    ComputeDevice.gpu: Exception('vulkan refused'),
                  },
                )
              : _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.cpu,
                  ),
                );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
        loraPath: '/lora/food.gguf',
        loraScale: 0.5,
      );

      expect(engines, hasLength(2));
      for (final engine in engines) {
        final params = engine.loadParams.single;
        expect(params.loras.single.path, '/lora/food.gguf');
        expect(params.loras.single.scale, 0.5);
      }
      expect(runtime.fellBackToCpu, isTrue);
    });

    test('GPU decode retry on CPU reloads with the same LoRA', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        engineFactory: () {
          final engine = engines.isEmpty
              ? _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.gpu,
                  ),
                  completeFailures: 1,
                )
              : _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.cpu,
                  ),
                );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
        loraPath: '/lora/food.gguf',
        loraScale: 0.8,
      );
      final reply = await runtime.complete(
        tier: LocalModelTier.standard,
        messages: _messages,
        maxTokens: 20,
        temperature: 0.1,
        jsonMode: true,
      );

      expect(reply, '{"ok":true}');
      expect(engines, hasLength(2));
      final retry = engines[1].loadParams.single;
      expect(retry.device, ComputeDevice.cpu);
      expect(retry.loras.single.path, '/lora/food.gguf');
      expect(retry.loras.single.scale, 0.8);
    });

    test('LiteRT-LM never receives custom LoRA adapters', () async {
      final engine = _FakeEngine(
        reportAfterLoad: const LocalEngineReport(device: LocalModelDevice.gpu),
      );
      final runtime = LlamaLocalRuntime(engineFactory: () => engine);

      await runtime.load(
        tier: LocalModelTier.custom,
        modelPath: '/models/QingKa-Food-Qwen3.5-2B.litertlm',
        loraPath: '/lora/food.gguf',
      );

      expect(engine.loadParams.single, isA<LiteRtLmModelParams>());
      expect(engine.loadParams.single.loras, isEmpty);
    });

    test('unload drops the adapter for the next load', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        engineFactory: () {
          final engine = _FakeEngine(
            reportAfterLoad: const LocalEngineReport(
              device: LocalModelDevice.cpu,
            ),
          );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
        loraPath: '/lora/food.gguf',
        loraScale: 0.6,
      );
      await runtime.unload();
      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: '/models/Qwen3.5-2B.gguf',
      );

      expect(engines, hasLength(2));
      expect(engines[0].loadParams.single.loras, hasLength(1));
      expect(engines[1].loadParams.single.loras, isEmpty);
    });

    test('LoRA load failure maps to a targeted message', () async {
      final runtime = LlamaLocalRuntime(
        engineFactory: () => _FakeEngine(
          loadFailures: {
            ComputeDevice.gpu: Exception('vulkan refused'),
            ComputeDevice.cpu: Exception(
              'failed to load lora adapter: mismatch',
            ),
          },
        ),
      );

      await expectLater(
        runtime.load(
          tier: LocalModelTier.standard,
          modelPath: '/models/Qwen3.5-2B.gguf',
          loraPath: '/lora/food.gguf',
        ),
        throwsA(
          isA<LocalModelException>().having(
            (error) => error.message,
            'message',
            allOf(contains('LoRA 适配器加载失败'), contains('mismatch')),
          ),
        ),
      );
    });
  });

  group('LlamaLocalRuntime NPU', () {
    const liteRtPath = '/models/QingKa-Food-Qwen.litertlm';
    const ggufPath = '/models/Qwen3.5-2B.gguf';

    test('npu .litertlm loads on NPU with the dispatch directory', () async {
      final engine = _FakeEngine(
        reportAfterLoad: const LocalEngineReport(device: LocalModelDevice.npu),
      );
      final runtime = LlamaLocalRuntime(
        isAndroid: true,
        engineFactory: () => engine,
      );

      await runtime.load(
        tier: LocalModelTier.custom,
        modelPath: liteRtPath,
        accelerator: LocalModelAccelerator.npu,
        npuDispatchDir: '/data/npu',
      );

      final params = engine.loadParams.single as LiteRtLmModelParams;
      expect(params.device, ComputeDevice.npu);
      expect(params.dispatchLibDir, '/data/npu');
      expect(runtime.activeDevice, LocalModelDevice.npu);
      expect(runtime.fellBackFromNpu, isFalse);
      expect(runtime.fellBackToCpu, isFalse);
    });

    test('npu .litertlm falls back to GPU when the NPU load fails', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        isAndroid: true,
        engineFactory: () {
          final engine = engines.isEmpty
              ? _FakeEngine(
                  loadFailures: {
                    ComputeDevice.npu: Exception('no vendor dispatcher'),
                  },
                )
              : _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.gpu,
                  ),
                );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.custom,
        modelPath: liteRtPath,
        accelerator: LocalModelAccelerator.npu,
        npuDispatchDir: '/data/npu',
      );

      expect(engines, hasLength(2));
      expect(
        (engines[0].loadParams.single as LiteRtLmModelParams).device,
        ComputeDevice.npu,
      );
      expect(engines[0].disposed, isTrue);
      expect(engines[1].loadParams.single.device, ComputeDevice.auto);
      expect(runtime.activeDevice, LocalModelDevice.gpu);
      expect(runtime.fellBackFromNpu, isTrue);
      expect(runtime.fellBackToCpu, isFalse);
    });

    test(
      'npu .litertlm falls back when the report does not confirm NPU',
      () async {
        final engines = <_FakeEngine>[];
        final runtime = LlamaLocalRuntime(
          isAndroid: true,
          engineFactory: () {
            final engine = _FakeEngine(
              reportAfterLoad: const LocalEngineReport(
                device: LocalModelDevice.gpu,
              ),
            );
            engines.add(engine);
            return engine;
          },
        );

        await runtime.load(
          tier: LocalModelTier.custom,
          modelPath: liteRtPath,
          accelerator: LocalModelAccelerator.npu,
        );

        expect(engines, hasLength(2));
        expect(engines[0].disposed, isTrue);
        expect(engines[1].loadParams.single.device, ComputeDevice.auto);
        expect(runtime.activeDevice, LocalModelDevice.gpu);
        expect(runtime.fellBackFromNpu, isTrue);
        expect(runtime.fellBackToCpu, isFalse);
      },
    );

    test('npu decode failure reloads on GPU and retries the request', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        isAndroid: true,
        engineFactory: () {
          final engine = engines.isEmpty
              ? _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.npu,
                  ),
                  completeFailures: 1,
                )
              : _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.gpu,
                  ),
                );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.custom,
        modelPath: liteRtPath,
        accelerator: LocalModelAccelerator.npu,
        npuDispatchDir: '/data/npu',
      );
      final reply = await runtime.complete(
        tier: LocalModelTier.custom,
        messages: _messages,
        maxTokens: 20,
        temperature: 0.1,
        jsonMode: true,
      );

      expect(reply, '{"ok":true}');
      expect(engines, hasLength(2));
      expect(engines[0].disposed, isTrue);
      expect(engines[1].loadParams.single.device, ComputeDevice.auto);
      expect(engines[1].completedPrompts, ['一碗米饭']);
      expect(runtime.activeDevice, LocalModelDevice.gpu);
      expect(runtime.fellBackFromNpu, isTrue);
      expect(runtime.fellBackToCpu, isFalse);
    });

    test('npu decode failure falls back from GPU to CPU and retries', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        isAndroid: true,
        engineFactory: () {
          final engine = switch (engines.length) {
            0 => _FakeEngine(
              reportAfterLoad: const LocalEngineReport(
                device: LocalModelDevice.npu,
              ),
              completeFailures: 1,
            ),
            1 => _FakeEngine(
              reportAfterLoad: const LocalEngineReport(
                device: LocalModelDevice.gpu,
              ),
              completeFailures: 1,
            ),
            _ => _FakeEngine(
              reportAfterLoad: const LocalEngineReport(
                device: LocalModelDevice.cpu,
              ),
            ),
          };
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.custom,
        modelPath: liteRtPath,
        accelerator: LocalModelAccelerator.npu,
      );
      final reply = await runtime.complete(
        tier: LocalModelTier.custom,
        messages: _messages,
        maxTokens: 20,
        temperature: 0.1,
        jsonMode: true,
      );

      expect(reply, '{"ok":true}');
      expect(engines, hasLength(3));
      expect(engines[2].loadParams.single.device, ComputeDevice.cpu);
      expect(runtime.activeDevice, LocalModelDevice.cpu);
      expect(runtime.fellBackFromNpu, isTrue);
      expect(runtime.fellBackToCpu, isTrue);
    });

    test('npu GGUF silently uses GPU without reporting NPU fallback', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        isAndroid: true,
        engineFactory: () {
          final engine = _FakeEngine(
            reportAfterLoad: const LocalEngineReport(
              device: LocalModelDevice.gpu,
            ),
          );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: ggufPath,
        accelerator: LocalModelAccelerator.npu,
      );

      expect(engines, hasLength(1));
      expect(engines.single.loadParams.single, isA<LlamaCppModelParams>());
      expect(engines.single.loadParams.single.device, ComputeDevice.gpu);
      expect(runtime.activeDevice, LocalModelDevice.gpu);
      expect(runtime.fellBackFromNpu, isFalse);
      expect(runtime.fellBackToCpu, isFalse);
    });

    test('npu GGUF silently uses CPU when GPU also fails', () async {
      final engines = <_FakeEngine>[];
      final runtime = LlamaLocalRuntime(
        isAndroid: true,
        engineFactory: () {
          final engine = engines.length < 2
              ? _FakeEngine(
                  backendFailures: {
                    GpuBackend.vulkan: Exception('vulkan refused'),
                    GpuBackend.opencl: Exception('opencl refused'),
                  },
                )
              : _FakeEngine(
                  reportAfterLoad: const LocalEngineReport(
                    device: LocalModelDevice.cpu,
                  ),
                );
          engines.add(engine);
          return engine;
        },
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: ggufPath,
        accelerator: LocalModelAccelerator.npu,
      );

      expect(engines, hasLength(3));
      expect(engines[2].loadParams.single.device, ComputeDevice.cpu);
      expect(runtime.activeDevice, LocalModelDevice.cpu);
      expect(runtime.fellBackFromNpu, isFalse);
      expect(runtime.fellBackToCpu, isTrue);
    });
  });

  group('LlamaLocalRuntime performance mode', () {
    const ggufPath = '/models/Qwen3.5-2B.gguf';
    const liteRtPath = '/models/QingKa-Food-Qwen.litertlm';

    test(
      'balanced GGUF limits threads and offloads three quarters of layers',
      () async {
        final engine = _FakeEngine(
          reportAfterLoad: const LocalEngineReport(
            device: LocalModelDevice.gpu,
          ),
        );
        final runtime = LlamaLocalRuntime(
          isAndroid: true,
          processorCount: 8,
          blockCountReader: (_) async => 32,
          engineFactory: () => engine,
        );

        await runtime.load(tier: LocalModelTier.standard, modelPath: ggufPath);

        final params = engine.loadParams.single as LlamaCppModelParams;
        expect(params.numberOfThreads, 4);
        expect(params.numberOfThreadsBatch, 2);
        expect(params.gpuLayers, 24);
        expect(params.preferredBackend, GpuBackend.vulkan);
      },
    );

    test('performance mode uses more threads and all GPU layers', () async {
      final engine = _FakeEngine(
        reportAfterLoad: const LocalEngineReport(device: LocalModelDevice.gpu),
      );
      final runtime = LlamaLocalRuntime(
        isAndroid: true,
        processorCount: 8,
        blockCountReader: (_) async => 32,
        engineFactory: () => engine,
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: ggufPath,
        performanceMode: LocalModelPerformanceMode.performance,
      );

      final params = engine.loadParams.single as LlamaCppModelParams;
      expect(params.numberOfThreads, 6);
      expect(params.numberOfThreadsBatch, 6);
      expect(params.gpuLayers, ModelParams.maxGpuLayers);
    });

    test('balanced caps threads and keeps headroom on small devices', () async {
      Future<LlamaCppModelParams> paramsFor(int cores) async {
        final engine = _FakeEngine(
          reportAfterLoad: const LocalEngineReport(
            device: LocalModelDevice.gpu,
          ),
        );
        final runtime = LlamaLocalRuntime(
          isAndroid: true,
          processorCount: cores,
          blockCountReader: (_) async => null,
          engineFactory: () => engine,
        );
        await runtime.load(tier: LocalModelTier.standard, modelPath: ggufPath);
        return engine.loadParams.single as LlamaCppModelParams;
      }

      final twelve = await paramsFor(12);
      expect(twelve.numberOfThreads, 4);
      expect(twelve.numberOfThreadsBatch, 2);
      expect(twelve.gpuLayers, ModelParams.maxGpuLayers);

      final four = await paramsFor(4);
      expect(four.numberOfThreads, 2);
      expect(four.numberOfThreadsBatch, 1);

      final two = await paramsFor(2);
      expect(two.numberOfThreads, 1);
      expect(two.numberOfThreadsBatch, 1);
    });

    test('balanced LiteRT-LM passes the limited thread count', () async {
      final engine = _FakeEngine(
        reportAfterLoad: const LocalEngineReport(device: LocalModelDevice.gpu),
      );
      final runtime = LlamaLocalRuntime(
        isAndroid: true,
        processorCount: 8,
        engineFactory: () => engine,
      );

      await runtime.load(tier: LocalModelTier.custom, modelPath: liteRtPath);

      final params = engine.loadParams.single as LiteRtLmModelParams;
      expect(params.numberOfThreads, 4);
    });

    test('balanced CPU-only also limits threads', () async {
      final engine = _FakeEngine(
        reportAfterLoad: const LocalEngineReport(device: LocalModelDevice.cpu),
      );
      final runtime = LlamaLocalRuntime(
        isAndroid: true,
        processorCount: 8,
        engineFactory: () => engine,
      );

      await runtime.load(
        tier: LocalModelTier.standard,
        modelPath: ggufPath,
        accelerator: LocalModelAccelerator.cpu,
      );

      final params = engine.loadParams.single as LlamaCppModelParams;
      expect(params.device, ComputeDevice.cpu);
      expect(params.numberOfThreads, 4);
      expect(params.numberOfThreadsBatch, 2);
    });
  });
}
