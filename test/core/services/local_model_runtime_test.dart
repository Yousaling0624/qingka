import 'package:flutter_test/flutter_test.dart';
import 'package:llamadart/llamadart.dart'
    show
        ComputeDevice,
        LlamaCppModelParams,
        LlamaModel,
        LiteRtLmModelParams,
        ModelParams;
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/services/local_model_runtime.dart';

class _FakeEngine implements LocalInferenceEngine {
  _FakeEngine({
    Map<ComputeDevice, Object>? loadFailures,
    this.reportAfterLoad,
    this.reportAfterComplete,
    this.completeFailures = 0,
    this.emptyCompletions = 0,
    this.failingCompletionsAfterReport = 0,
  }) : loadFailures = loadFailures ?? const {};

  final Map<ComputeDevice, Object> loadFailures;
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
    final failure = loadFailures[params.device];
    if (failure != null) throw failure;
    _report = reportAfterLoad;
  }

  @override
  Future<String> complete({
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    required double temperature,
    required bool jsonMode,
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

  @override
  Future<LocalEngineReport?> loadReport() async => _report;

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
      expect(engines[0].disposed, isTrue);
      expect(engines[1].loadParams.single.device, ComputeDevice.cpu);
      expect(runtime.isLoaded, isTrue);
      expect(runtime.activeDevice, LocalModelDevice.cpu);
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
}
