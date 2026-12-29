import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:llamadart/llamadart.dart' show LlamaModel, ModelParams;
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/recognition_progress.dart';
import 'package:qingka/core/services/local_model_runtime.dart';
import 'package:qingka/core/services/local_model_service.dart';

import '../../support/local_model_fakes.dart';

class _HotEngine implements LocalInferenceEngine {
  bool loaded = false;
  bool hotSupported = true;
  Object? updateFailure;
  final List<({String? path, double scale})> updates = [];
  int loadCalls = 0;

  @override
  Future<void> load({
    required LlamaModel model,
    required ModelParams params,
  }) async {
    loadCalls++;
    loaded = true;
  }

  @override
  Future<String> complete({
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    required double temperature,
    required bool jsonMode,
    void Function(RecognitionProgress)? onProgress,
  }) async => '{"items":[]}';

  @override
  Future<void> updateLora({String? loraPath, required double loraScale}) async {
    if (updateFailure != null) throw updateFailure!;
    if (!hotSupported) throw Exception('adapter rejected');
    updates.add((path: loraPath, scale: loraScale));
  }

  @override
  Future<LocalEngineReport?> loadReport() async => null;

  @override
  void cancelGeneration() {}

  @override
  Future<void> dispose() async => loaded = false;
}

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  group('LlamaLocalRuntime.updateLora', () {
    test(
      'hot-swaps GGUF LoRA on loaded standard tier without reload',
      () async {
        final engine = _HotEngine()..hotSupported = true;
        final runtime = LlamaLocalRuntime(
          engineFactory: () => engine,
          isAndroid: true,
          blockCountReader: (_) async => 28,
        );
        await runtime.load(
          tier: LocalModelTier.standard,
          modelPath: '/m.gguf',
          loraPath: '/old.gguf',
          loraScale: 1.0,
        );
        expect(engine.loadCalls, 1);

        final ok = await runtime.updateLora(
          loraPath: '/new.gguf',
          loraScale: 0.7,
        );
        expect(ok, isTrue);
        expect(engine.loadCalls, 1);
        expect(runtime.isLoaded, isTrue);
        expect(engine.updates.single.path, '/new.gguf');
        expect(engine.updates.single.scale, 0.7);

        final disableOk = await runtime.updateLora(
          loraPath: null,
          loraScale: 0.7,
        );
        expect(disableOk, isTrue);
        expect(engine.updates.last.path, isNull);
        expect(engine.loadCalls, 1);
      },
    );

    test('falls back to reloading base model when hot-swap throws', () async {
      final engine = _HotEngine()..hotSupported = true;
      engine.updateFailure = StateError('driver rejected');
      final runtime = LlamaLocalRuntime(
        engineFactory: () => engine,
        isAndroid: true,
      );
      await runtime.load(tier: LocalModelTier.standard, modelPath: '/m.gguf');

      final ok = await runtime.updateLora(
        loraPath: '/bad.gguf',
        loraScale: 1.2,
      );
      expect(ok, isFalse);
      expect(engine.loadCalls, greaterThan(1));
      expect(engine.updates, isEmpty);
    });

    test(
      'returns false for LiteRT-LM models so caller uses reload path',
      () async {
        final engine = _HotEngine();
        final runtime = LlamaLocalRuntime(engineFactory: () => engine);
        await runtime.load(
          tier: LocalModelTier.custom,
          modelPath: '/m.litertlm',
        );
        final ok = await runtime.updateLora(loraPath: '/a.gguf', loraScale: 1);
        expect(ok, isFalse);
        expect(engine.updates, isEmpty);
      },
    );
  });

  group('LocalModelService LoRA hot-swap integration', () {
    test(
      'setLoraScale and setLoraEnabled hot-update without unloading',
      () async {
        final runtime = FakeLocalRuntime(hotLora: true)
          ..activeDeviceValue = LocalModelDevice.gpu;
        final store = FakeLocalStore(installed: {LocalModelTier.standard});
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );
        await service.importLora(
          LocalLoraImport(
            name: 'a.gguf',
            sizeBytes: 64,
            openRead: () => Stream.value([71, 71, 85, 70]),
          ),
        );
        await service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(service.state.loadedTier, LocalModelTier.standard);

        await service.setLoraScale(0.65);
        expect(runtime.unloadCount, 0);
        expect(service.state.loadedTier, LocalModelTier.standard);
        expect(service.state.loraScale, 0.65);
        expect(runtime.loraUpdates.last.loraScale, 0.65);
        expect(runtime.loraUpdates.last.loraPath, isNotNull);

        await service.setLoraEnabled(false);
        expect(runtime.unloadCount, 0);
        expect(service.state.loadedTier, LocalModelTier.standard);
        expect(runtime.loraUpdates.last.loraPath, isNull);
        expect(
          await db.getSetting(SettingsKeys.localModelLoraEnabled),
          'false',
        );

        service.dispose();
      },
    );

    test('failed hot-update safely falls back to unloading model', () async {
      final runtime = FakeLocalRuntime(hotLora: true);
      final store = FakeLocalStore(installed: {LocalModelTier.standard});
      final service = makeLocalModelService(db, runtime: runtime, store: store);
      await service.importLora(
        LocalLoraImport(
          name: 'a.gguf',
          sizeBytes: 64,
          openRead: () => Stream.value([71, 71, 85, 70]),
        ),
      );
      await service.complete(
        tier: LocalModelTier.standard,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );
      final unloadsBefore = runtime.unloadCount;
      runtime.loraUpdateFailure = Exception('backend error');

      await service.setLoraScale(0.8);

      expect(runtime.unloadCount, greaterThan(unloadsBefore));
      expect(service.state.loadedTier, isNull);
      expect(service.state.loraScale, 0.8);
      service.dispose();
    });

    test(
      'non-LoRA tiers keep unloading fallback when hot-swap not applicable',
      () async {
        final runtime = FakeLocalRuntime(hotLora: true);
        final store = FakeLocalStore(installed: {LocalModelTier.vision});
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );
        await service.importLora(
          LocalLoraImport(
            name: 'a.gguf',
            sizeBytes: 64,
            openRead: () => Stream.value([71, 71, 85, 70]),
          ),
        );
        await service.complete(
          tier: LocalModelTier.vision,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        await service.setLoraScale(0.5);
        expect(service.state.loadedTier, isNull);
        service.dispose();
      },
    );
    test('complete emits loadingLora before inference when LoRA active and loadingModel otherwise', () async {
      final runtime = FakeLocalRuntime();
      final store = FakeLocalStore(installed: {LocalModelTier.standard});
      final service = makeLocalModelService(db, runtime: runtime, store: store);
      await service.importLora(
        LocalLoraImport(
          name: 'lora.gguf',
          sizeBytes: 64,
          openRead: () => Stream.value([71, 71, 85, 70]),
        ),
      );
      final stages = <RecognitionStage>[];
      await service.complete(
        tier: LocalModelTier.standard,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
        onProgress: (p) => stages.add(p.stage),
      );
      expect(stages.first, RecognitionStage.loadingLora);
      expect(stages, isNot(contains(RecognitionStage.loadingModel)));

      await service.setLoraEnabled(false);
      final plainStages = <RecognitionStage>[];
      await service.complete(
        tier: LocalModelTier.standard,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
        onProgress: (p) => plainStages.add(p.stage),
      );
      expect(plainStages.first, RecognitionStage.loadingModel);
      service.dispose();
    });
  });
}
