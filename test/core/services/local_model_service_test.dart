import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/local_model_runtime.dart';
import 'package:qingka/core/services/local_model_service.dart';

import '../../support/local_model_fakes.dart';

LocalLoraImport _loraImport({
  String name = 'qingka-lora.gguf',
  int? sizeBytes = 1024,
}) {
  return LocalLoraImport(
    name: name,
    sizeBytes: sizeBytes,
    openRead: () => Stream<List<int>>.value(const [0x47, 0x55, 0x47, 0x46]),
  );
}

LocalNpuLibraryImport _npuImport({
  String name = 'libLiteRtDispatch_Qualcomm.so',
  int? sizeBytes = 2048,
}) {
  return LocalNpuLibraryImport(
    name: name,
    sizeBytes: sizeBytes,
    openRead: () => Stream<List<int>>.value(const [0x7f, 0x45, 0x4c, 0x46]),
  );
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('liteDescribeIssue', () {
    test('accepts a short single-food phrase', () {
      expect(liteDescribeIssue('一碗米饭', const []), isNull);
      expect(liteDescribeIssue('两个鸡蛋', const []), isNull);
      expect(liteDescribeIssue('和牛汉堡', const []), isNull);
    });

    test('rejects follow-up edits and long text', () {
      expect(
        liteDescribeIssue('米饭', const [
          AiFoodItem(
            name: '米饭',
            grams: 150,
            calories: 174,
            proteinG: 0,
            fatG: 0,
            carbsG: 0,
            sodiumMg: 0,
          ),
        ]),
        contains('多轮'),
      );
      expect(liteDescribeIssue('一碗米饭再加一个苹果', const []), isNotNull);
      expect(liteDescribeIssue('中午吃了两碗米饭、番茄炒蛋和半杯可乐', const []), isNotNull);
      expect(liteDescribeIssue('a' * 25, const []), contains('简短'));
    });

    test('rejects multiple quantities', () {
      expect(liteDescribeIssue('一碗米饭两个鸡蛋', const []), liteMultiItemMessage);
    });
  });

  group('LocalModelService', () {
    test('initialize reads selection and detects downloaded tiers', () async {
      final store = FakeLocalStore(installed: {LocalModelTier.standard});
      final service = makeLocalModelService(db, store: store);
      await db.setSetting(
        SettingsKeys.localModelTier,
        LocalModelTier.lite.name,
      );

      await service.initialize();

      expect(service.state.initialized, isTrue);
      expect(service.state.selectedTier, LocalModelTier.lite);
      expect(service.state.installedTiers, {LocalModelTier.standard});
      expect(service.state.isReady, isFalse);
      expect(service.state.loadedTier, isNull);
      service.dispose();
    });

    test('initialize defaults to the 2B tier and checks each tier', () async {
      final store = FakeLocalStore();
      final service = makeLocalModelService(db, store: store);

      await service.initialize();

      expect(service.state.selectedTier, LocalModelTier.standard);
      expect(store.locateCalls, LocalModelTier.values);
      expect(service.state.isReady, isFalse);
      service.dispose();
    });

    test('unsupported device reports a reason and blocks actions', () async {
      final store = FakeLocalStore();
      final service = makeLocalModelService(
        db,
        store: store,
        platform: const LocalModelPlatformSupport(
          supported: false,
          reason: '暂不支持 32 位设备',
        ),
      );

      await service.initialize();
      expect(service.state.supported, isFalse);
      expect(service.state.unsupportedReason, '暂不支持 32 位设备');
      expect(store.locateCalls, isEmpty);
      await expectLater(
        service.download(LocalModelTier.standard),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            '暂不支持 32 位设备',
          ),
        ),
      );
      await expectLater(
        service.selectTier(LocalModelTier.lite),
        throwsA(isA<LocalModelException>()),
      );
      await expectLater(
        service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        ),
        throwsA(isA<LocalModelException>()),
      );
      service.dispose();
    });

    test('download reports progress, selects tier and loads lazily', () async {
      final runtime = FakeLocalRuntime();
      final store = FakeLocalStore();
      final service = makeLocalModelService(db, runtime: runtime, store: store);
      final progress = <double>[];
      service.addListener(() => progress.add(service.state.downloadProgress));

      await service.download(LocalModelTier.standard);

      expect(store.downloadCalls, [LocalModelTier.standard]);
      expect(service.state.isInstalled(LocalModelTier.standard), isTrue);
      expect(service.state.selectedTier, LocalModelTier.standard);
      expect(service.state.isReady, isTrue);
      expect(service.state.downloadProgress, 1);
      expect(service.state.downloadingTier, isNull);
      expect(runtime.loadCount, 0);
      expect(progress, contains(0.25));
      expect(
        await db.getSetting(SettingsKeys.localModelTier),
        LocalModelTier.standard.name,
      );

      await service.complete(
        tier: LocalModelTier.standard,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 50,
      );
      expect(runtime.loadCount, 1);
      expect(runtime.loadedTiers, [LocalModelTier.standard]);
      expect(runtime.loadedPaths, ['/models/Qwen3.5-2B-UD-Q4_K_XL.gguf']);
      expect(runtime.projectorPaths, ['/models/mmproj-F16.gguf']);
      expect(service.state.loadedTier, LocalModelTier.standard);
      service.dispose();
    });

    test(
      'accelerator defaults to GPU-first, is passed to runtime and persists',
      () async {
        final runtime = FakeLocalRuntime()
          ..activeDeviceValue = LocalModelDevice.gpu;
        final store = FakeLocalStore(installed: {LocalModelTier.standard});
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );

        await service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(service.state.accelerator, LocalModelAccelerator.auto);
        expect(runtime.accelerators, [LocalModelAccelerator.auto]);
        expect(service.state.loadedDevice, LocalModelDevice.gpu);
        expect(service.state.fellBackToCpu, isFalse);

        await service.setAccelerator(LocalModelAccelerator.cpu);
        expect(service.state.accelerator, LocalModelAccelerator.cpu);
        expect(service.state.loadedTier, isNull);
        expect(service.state.loadedDevice, isNull);
        expect(runtime.unloadCount, 1);
        expect(
          await db.getSetting(SettingsKeys.localModelAccelerator),
          LocalModelAccelerator.cpu.name,
        );

        runtime.activeDeviceValue = LocalModelDevice.cpu;
        await service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(runtime.accelerators, [
          LocalModelAccelerator.auto,
          LocalModelAccelerator.cpu,
        ]);
        expect(service.state.loadedDevice, LocalModelDevice.cpu);
        expect(service.state.fellBackToCpu, isFalse);

        final restarted = makeLocalModelService(
          db,
          runtime: FakeLocalRuntime(),
          store: store,
        );
        await restarted.initialize();
        expect(restarted.state.accelerator, LocalModelAccelerator.cpu);
        restarted.dispose();
        service.dispose();
      },
    );

    test(
      'reports CPU fallback from runtime load and after generation',
      () async {
        final runtime = FakeLocalRuntime()
          ..activeDeviceValue = LocalModelDevice.cpu
          ..fellBackToCpuValue = true;
        final store = FakeLocalStore(
          installed: {LocalModelTier.standard, LocalModelTier.custom},
        );
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );

        await service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(service.state.loadedDevice, LocalModelDevice.cpu);
        expect(service.state.fellBackToCpu, isTrue);
        service.dispose();

        // LiteRT-LM creates its engine on first generation and may fall back
        // then, after load initially reported the GPU.
        final liteRtRuntime = FakeLocalRuntime()
          ..activeDeviceValue = LocalModelDevice.gpu
          ..activeDeviceAfterComplete = LocalModelDevice.cpu
          ..fellBackToCpuAfterComplete = true;
        final liteRtService = makeLocalModelService(
          db,
          runtime: liteRtRuntime,
          store: store,
        );
        await liteRtService.complete(
          tier: LocalModelTier.custom,
          messages: const [LocalPromptMessage.user('一碗米饭')],
          maxTokens: 10,
        );
        expect(liteRtService.state.loadedTier, LocalModelTier.custom);
        expect(liteRtService.state.loadedDevice, LocalModelDevice.cpu);
        expect(liteRtService.state.fellBackToCpu, isTrue);
        liteRtService.dispose();
      },
    );

    test(
      'generation failure after CPU fallback still syncs device state',
      () async {
        late final FakeLocalRuntime runtime;
        runtime = FakeLocalRuntime()
          ..activeDeviceValue = LocalModelDevice.gpu
          ..onComplete = (tier, messages) async {
            runtime.activeDeviceValue = LocalModelDevice.cpu;
            runtime.fellBackToCpuValue = true;
            throw FakeRuntimeFailure('decode exploded');
          };
        final store = FakeLocalStore(installed: {LocalModelTier.custom});
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );

        await expectLater(
          service.complete(
            tier: LocalModelTier.custom,
            messages: const [LocalPromptMessage.user('一碗米饭')],
            maxTokens: 10,
          ),
          throwsA(
            isA<LocalModelException>().having(
              (e) => e.message,
              'message',
              contains('decode exploded'),
            ),
          ),
        );
        expect(service.state.loadedTier, LocalModelTier.custom);
        expect(service.state.loadedDevice, LocalModelDevice.cpu);
        expect(service.state.fellBackToCpu, isTrue);
        service.dispose();
      },
    );

    test('runtime unloaded by a failed retry clears loaded state', () async {
      late final FakeLocalRuntime runtime;
      runtime = FakeLocalRuntime()
        ..activeDeviceValue = LocalModelDevice.gpu
        ..onComplete = (tier, messages) async {
          await runtime.unload();
          throw FakeRuntimeFailure('cpu reload failed');
        };
      final store = FakeLocalStore(installed: {LocalModelTier.custom});
      final service = makeLocalModelService(db, runtime: runtime, store: store);

      await expectLater(
        service.complete(
          tier: LocalModelTier.custom,
          messages: const [LocalPromptMessage.user('一碗米饭')],
          maxTokens: 10,
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('cpu reload failed'),
          ),
        ),
      );
      expect(runtime.isLoaded, isFalse);
      expect(service.state.loadedTier, isNull);
      expect(service.state.loadedDevice, isNull);
      expect(service.state.fellBackToCpu, isFalse);
      service.dispose();
    });

    test(
      'accelerator change waits for an in-flight request and unloads',
      () async {
        final started = Completer<void>();
        final release = Completer<void>();
        final runtime = FakeLocalRuntime()
          ..activeDeviceValue = LocalModelDevice.gpu
          ..onComplete = (tier, messages) async {
            started.complete();
            await release.future;
            return '{"ok":true}';
          };
        final store = FakeLocalStore(installed: {LocalModelTier.standard});
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );

        final inference = service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        await started.future;

        final switching = service.setAccelerator(LocalModelAccelerator.cpu);
        await Future<void>.delayed(Duration.zero);
        expect(service.state.accelerator, LocalModelAccelerator.auto);
        expect(runtime.unloadCount, 0);

        release.complete();
        expect((await inference), '{"ok":true}');
        await switching;

        expect(service.state.accelerator, LocalModelAccelerator.cpu);
        expect(service.state.loadedTier, isNull);
        expect(service.state.loadedDevice, isNull);
        expect(runtime.unloadCount, 1);
        expect(
          await db.getSetting(SettingsKeys.localModelAccelerator),
          LocalModelAccelerator.cpu.name,
        );
        service.dispose();
      },
    );

    test('accelerator cannot change during an active download', () async {
      final store = FakeLocalStore()..downloadGate = Completer<void>();
      final service = makeLocalModelService(db, store: store);
      await service.initialize();

      final future = service.download(LocalModelTier.standard);
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        service.setAccelerator(LocalModelAccelerator.cpu),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('下载中'),
          ),
        ),
      );
      expect(service.state.accelerator, LocalModelAccelerator.auto);

      store.downloadGate!.complete();
      await future;
      service.dispose();
    });

    test('download already installed tier just selects it', () async {
      final store = FakeLocalStore(installed: {LocalModelTier.lite});
      final service = makeLocalModelService(db, store: store);
      await service.initialize();

      await service.download(LocalModelTier.lite);

      expect(store.downloadCalls, isEmpty);
      expect(service.state.selectedTier, LocalModelTier.lite);
      service.dispose();
    });

    test('cancel during download resets state without installing', () async {
      final store = FakeLocalStore()..downloadGate = Completer<void>();
      final service = makeLocalModelService(db, store: store);
      await service.initialize();

      final future = service.download(LocalModelTier.standard);
      await Future<void>.delayed(Duration.zero);
      expect(service.state.isDownloading, isTrue);
      expect(service.state.downloadingTier, LocalModelTier.standard);
      expect(service.state.downloadProgress, closeTo(0.25, 0.0001));

      service.cancelDownload();
      store.downloadGate!.complete();
      await future;

      expect(service.state.isDownloading, isFalse);
      expect(service.state.isInstalled(LocalModelTier.standard), isFalse);
      expect(service.state.downloadError, isNull);
      service.dispose();
    });

    test('download failure maps storage errors and clears progress', () async {
      final store = FakeLocalStore()
        ..downloadFailure = Exception('No space left on device');
      final service = makeLocalModelService(db, store: store);

      await expectLater(
        service.download(LocalModelTier.lite),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('存储空间不足'),
          ),
        ),
      );

      expect(service.state.isDownloading, isFalse);
      expect(service.state.downloadError, contains('存储空间不足'));
      expect(service.state.isInstalled(LocalModelTier.lite), isFalse);
      service.dispose();
    });

    test('rejects a second download while one is running', () async {
      final store = FakeLocalStore()..downloadGate = Completer<void>();
      final service = makeLocalModelService(db, store: store);

      final first = service.download(LocalModelTier.standard);
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        service.download(LocalModelTier.lite),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('已有模型正在下载'),
          ),
        ),
      );

      store.downloadGate!.complete();
      await first;
      service.dispose();
    });

    test('selectTier persists and unloads a different loaded tier', () async {
      final runtime = FakeLocalRuntime();
      final store = FakeLocalStore(
        installed: {LocalModelTier.standard, LocalModelTier.lite},
      );
      final service = makeLocalModelService(db, runtime: runtime, store: store);
      await service.complete(
        tier: LocalModelTier.standard,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );
      expect(service.state.loadedTier, LocalModelTier.standard);

      await service.selectTier(LocalModelTier.lite);

      expect(service.state.selectedTier, LocalModelTier.lite);
      expect(
        await db.getSetting(SettingsKeys.localModelTier),
        LocalModelTier.lite.name,
      );
      expect(runtime.unloadCount, 1);
      expect(service.state.loadedTier, isNull);
      service.dispose();
    });

    test('deleteTier unloads before removing files', () async {
      final runtime = FakeLocalRuntime();
      final store = FakeLocalStore(installed: {LocalModelTier.lite});
      final service = makeLocalModelService(db, runtime: runtime, store: store);
      await service.complete(
        tier: LocalModelTier.lite,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );

      await service.deleteTier(LocalModelTier.lite);

      expect(runtime.unloadCount, 1);
      expect(store.removed, [LocalModelTier.lite]);
      expect(service.state.isInstalled(LocalModelTier.lite), isFalse);
      expect(service.state.loadedTier, isNull);
      service.dispose();
    });

    test('complete rejects missing models and lite vision requests', () async {
      final runtime = FakeLocalRuntime();
      final store = FakeLocalStore(installed: {LocalModelTier.lite});
      final service = makeLocalModelService(db, runtime: runtime, store: store);
      await service.initialize();

      await expectLater(
        service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('尚未下载'),
          ),
        ),
      );
      await expectLater(
        service.complete(
          tier: LocalModelTier.lite,
          messages: const [
            LocalPromptMessage.user('看看这张图', imagePath: '/temp/a.jpg'),
          ],
          maxTokens: 10,
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            liteVisionUnsupportedMessage,
          ),
        ),
      );
      expect(runtime.loadCount, 0);
      expect(runtime.prompts, isEmpty);
      service.dispose();
    });

    test(
      'custom tier runs text without projector and rejects vision',
      () async {
        final runtime = FakeLocalRuntime();
        final store = FakeLocalStore(installed: {LocalModelTier.custom});
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );

        final reply = await service.complete(
          tier: LocalModelTier.custom,
          messages: const [LocalPromptMessage.user('红烧肉配米饭')],
          maxTokens: 100,
        );
        expect(reply, isNotEmpty);
        expect(runtime.loadedTier, LocalModelTier.custom);
        expect(runtime.loadedPaths.single, contains('QingKa-Food'));
        expect(runtime.projectorPaths.single, isEmpty);

        await expectLater(
          service.complete(
            tier: LocalModelTier.custom,
            messages: const [
              LocalPromptMessage.user('看看这张图', imagePath: '/temp/a.jpg'),
            ],
            maxTokens: 10,
          ),
          throwsA(
            isA<LocalModelException>().having(
              (e) => e.message,
              'message',
              textOnlyVisionUnsupportedMessage,
            ),
          ),
        );
        expect(LocalModelTier.custom.supportsMultiItem, isTrue);
        expect(LocalModelTier.custom.supportsVision, isFalse);
        expect(LocalModelCatalog.custom.projectorFile, isNull);
        service.dispose();
      },
    );

    test('complete serializes concurrent inference calls', () async {
      final runtime = FakeLocalRuntime();
      final store = FakeLocalStore(installed: {LocalModelTier.lite});
      final service = makeLocalModelService(db, runtime: runtime, store: store);
      final gate = Completer<void>();
      var active = 0;
      var maxActive = 0;
      runtime.onComplete = (tier, messages) async {
        active++;
        if (active > maxActive) maxActive = active;
        try {
          if (messages.first.text == 'first') await gate.future;
          return '{"items":[{"name":"苹果","grams":100,"calories":52}],"reply":"ok"}';
        } finally {
          active--;
        }
      };

      final first = service.complete(
        tier: LocalModelTier.lite,
        messages: const [LocalPromptMessage.system('first')],
        maxTokens: 20,
      );
      final second = service.complete(
        tier: LocalModelTier.lite,
        messages: const [LocalPromptMessage.system('second')],
        maxTokens: 30,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(runtime.prompts, hasLength(1));
      gate.complete();
      await Future.wait([first, second]);

      expect(maxActive, 1);
      expect(runtime.prompts, hasLength(2));
      expect(runtime.loadCount, 1);
      service.dispose();
    });

    test('load failure maps memory errors into state and exception', () async {
      final runtime = FakeLocalRuntime()
        ..loadFailure = FakeRuntimeFailure('failed to allocate memory');
      final store = FakeLocalStore(installed: {LocalModelTier.standard});
      final service = makeLocalModelService(db, runtime: runtime, store: store);

      await expectLater(
        service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('内存不足'),
          ),
        ),
      );

      expect(service.state.loadedTier, isNull);
      expect(service.state.loadingTier, isNull);
      expect(service.state.loadError, contains('内存不足'));
      service.dispose();
    });

    test('inference failure is wrapped and keeps the model loaded', () async {
      final runtime = FakeLocalRuntime()
        ..completeFailure = FakeRuntimeFailure('decode exploded');
      final store = FakeLocalStore(installed: {LocalModelTier.lite});
      final service = makeLocalModelService(db, runtime: runtime, store: store);

      await expectLater(
        service.complete(
          tier: LocalModelTier.lite,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('decode exploded'),
          ),
        ),
      );
      expect(service.state.loadedTier, LocalModelTier.lite);
      service.dispose();
    });

    test('download source defaults to domestic and can be switched', () async {
      final store = FakeLocalStore();
      final service = makeLocalModelService(db, store: store);

      await service.initialize();
      expect(service.state.downloadSource, LocalModelDownloadSource.domestic);

      await service.download(LocalModelTier.standard);
      expect(store.downloadSources, [LocalModelDownloadSource.domestic]);

      await service.setDownloadSource(LocalModelDownloadSource.huggingFace);
      expect(
        service.state.downloadSource,
        LocalModelDownloadSource.huggingFace,
      );
      expect(
        await db.getSetting(SettingsKeys.localModelSource),
        LocalModelDownloadSource.huggingFace.name,
      );

      await service.download(LocalModelTier.lite);
      expect(store.downloadSources, [
        LocalModelDownloadSource.domestic,
        LocalModelDownloadSource.huggingFace,
      ]);

      final restarted = makeLocalModelService(db, store: store);
      await restarted.initialize();
      expect(
        restarted.state.downloadSource,
        LocalModelDownloadSource.huggingFace,
      );
      restarted.dispose();
      service.dispose();
    });

    test('download source cannot change during an active download', () async {
      final store = FakeLocalStore()..downloadGate = Completer<void>();
      final service = makeLocalModelService(db, store: store);
      await service.initialize();

      final future = service.download(LocalModelTier.standard);
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        service.setDownloadSource(LocalModelDownloadSource.huggingFace),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('下载中'),
          ),
        ),
      );
      expect(service.state.downloadSource, LocalModelDownloadSource.domestic);

      store.downloadGate!.complete();
      await future;
      service.dispose();
    });

    test('model files list the selected source first with fallback', () {
      final file = LocalModelCatalog.standard.modelFile;

      final domestic = file.downloadUris(LocalModelDownloadSource.domestic);
      expect(domestic.map((uri) => uri.host), [
        'hf-mirror.com',
        'huggingface.co',
      ]);

      final huggingFace = file.downloadUris(
        LocalModelDownloadSource.huggingFace,
      );
      expect(huggingFace.map((uri) => uri.host), [
        'huggingface.co',
        'hf-mirror.com',
      ]);

      expect(file.allDownloadUris.map((uri) => uri.host).toSet(), {
        'hf-mirror.com',
        'huggingface.co',
      });
    });

    test(
      'resetAll cancels downloads, unloads and removes every tier',
      () async {
        final runtime = FakeLocalRuntime();
        final store = FakeLocalStore(
          installed: {LocalModelTier.standard, LocalModelTier.lite},
        );
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );
        await service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        await db.setSetting(
          SettingsKeys.localModelTier,
          LocalModelTier.lite.name,
        );
        await service.setDownloadSource(LocalModelDownloadSource.huggingFace);
        await service.setAccelerator(LocalModelAccelerator.cpu);
        await service.importLora(_loraImport());
        await service.importNpuLibrary(_npuImport());
        await service.setPerformanceMode(LocalModelPerformanceMode.performance);

        await service.resetAll();

        // One unload from switching the accelerator, one from the reset.
        expect(runtime.unloadCount, 2);
        expect(store.removed, containsAll(LocalModelTier.values));
        expect(store.removeLoraCalls, 1);
        expect(store.removeNpuCalls, 1);
        expect(service.state.installedTiers, isEmpty);
        expect(service.state.loadedTier, isNull);
        expect(service.state.selectedTier, LocalModelTier.standard);
        expect(service.state.downloadSource, LocalModelDownloadSource.domestic);
        expect(service.state.accelerator, LocalModelAccelerator.auto);
        expect(
          service.state.performanceMode,
          LocalModelPerformanceMode.balanced,
        );
        expect(service.state.npuDispatch, isNull);
        expect(service.state.loraAdapter, isNull);
        expect(service.state.loraEnabled, isTrue);
        expect(service.state.loraScale, LocalModelCatalog.loraDefaultScale);
        expect(await db.getSetting(SettingsKeys.localModelTier), '');
        expect(await db.getSetting(SettingsKeys.localModelSource), '');
        expect(await db.getSetting(SettingsKeys.localModelAccelerator), '');
        expect(await db.getSetting(SettingsKeys.localModelPerformance), '');
        expect(await db.getSetting(SettingsKeys.localModelLoraEnabled), '');
        expect(await db.getSetting(SettingsKeys.localModelLoraScale), '');
        service.dispose();
      },
    );

    test('resetAll wins over an initialize that finishes later', () async {
      final store = FakeLocalStore(installed: {LocalModelTier.standard})
        ..locateGate = Completer<void>();
      final service = makeLocalModelService(db, store: store);
      await db.setSetting(
        SettingsKeys.localModelTier,
        LocalModelTier.lite.name,
      );
      await db.setSetting(
        SettingsKeys.localModelSource,
        LocalModelDownloadSource.huggingFace.name,
      );

      final init = service.initialize();
      await Future<void>.delayed(Duration.zero);
      final reset = service.resetAll();
      await Future<void>.delayed(Duration.zero);
      store.locateGate!.complete();
      await Future.wait([init, reset]);

      expect(service.state.initialized, isTrue);
      expect(service.state.selectedTier, LocalModelTier.standard);
      expect(service.state.downloadSource, LocalModelDownloadSource.domestic);
      expect(service.state.installedTiers, isEmpty);
      service.dispose();
    });

    test('imports a GGUF LoRA and applies it only to the 2B tier', () async {
      final runtime = FakeLocalRuntime();
      final store = FakeLocalStore(
        installed: {
          LocalModelTier.standard,
          LocalModelTier.lite,
          LocalModelTier.custom,
        },
      );
      final service = makeLocalModelService(db, runtime: runtime, store: store);

      await service.importLora(_loraImport());

      expect(service.state.loraAdapter?.fileName, 'qingka-lora.gguf');
      expect(service.state.loraAdapter?.path, '/models/lora/lora_adapter.gguf');
      expect(service.state.loraAdapter?.sizeBytes, 1024);
      expect(service.state.loraEnabled, isTrue);
      expect(service.state.loraScale, 1.0);
      expect(service.state.isLoraActive, isTrue);
      expect(store.savedLoraNames, ['qingka-lora.gguf']);
      expect(store.savedLoraSizes, [1024]);
      expect(await db.getSetting(SettingsKeys.localModelLoraEnabled), 'true');
      expect(await db.getSetting(SettingsKeys.localModelLoraScale), '1.00');

      await service.complete(
        tier: LocalModelTier.standard,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );
      expect(runtime.loraPaths, ['/models/lora/lora_adapter.gguf']);
      expect(runtime.loraScales, [1.0]);

      await service.complete(
        tier: LocalModelTier.custom,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );
      expect(runtime.loraPaths.last, isNull);

      await service.complete(
        tier: LocalModelTier.lite,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );
      expect(runtime.loraPaths.last, isNull);
      service.dispose();
    });

    test('rejects non-GGUF files without touching the store', () async {
      final store = FakeLocalStore();
      final service = makeLocalModelService(db, store: store);
      await service.initialize();

      await expectLater(
        service.importLora(_loraImport(name: 'adapter.safetensors')),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            allOf(contains('.gguf'), contains('convert_lora_to_gguf.py')),
          ),
        ),
      );
      expect(store.savedLoraNames, isEmpty);
      expect(service.state.loraAdapter, isNull);
      service.dispose();
    });

    test('unsupported device blocks importing a LoRA adapter', () async {
      final store = FakeLocalStore();
      final service = makeLocalModelService(
        db,
        store: store,
        platform: const LocalModelPlatformSupport(
          supported: false,
          reason: '暂不支持 32 位设备',
        ),
      );
      await service.initialize();

      await expectLater(
        service.importLora(_loraImport()),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('暂不支持 32 位设备'),
          ),
        ),
      );
      expect(store.savedLoraNames, isEmpty);
      service.dispose();
    });

    test('failed import keeps the previous adapter and maps errors', () async {
      final store = FakeLocalStore();
      final service = makeLocalModelService(db, store: store);
      await service.importLora(_loraImport(name: 'first.gguf'));

      store.saveLoraFailure = LocalModelException('文件不是有效的 GGUF 文件');
      await expectLater(
        service.importLora(_loraImport(name: 'bad.gguf')),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            '文件不是有效的 GGUF 文件',
          ),
        ),
      );
      expect(service.state.loraAdapter?.fileName, 'first.gguf');

      store.saveLoraFailure = Exception('No space left on device');
      await expectLater(
        service.importLora(_loraImport(name: 'big.gguf')),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('存储空间不足'),
          ),
        ),
      );
      expect(service.state.loraAdapter?.fileName, 'first.gguf');
      service.dispose();
    });

    test(
      'enabled flag and scale persist, clamp and unload the model',
      () async {
        final runtime = FakeLocalRuntime()
          ..activeDeviceValue = LocalModelDevice.gpu;
        final store = FakeLocalStore(installed: {LocalModelTier.standard});
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );
        await service.importLora(_loraImport());
        await service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(service.state.loadedTier, LocalModelTier.standard);

        await service.setLoraScale(0.8);
        expect(service.state.loraScale, 0.8);
        expect(service.state.loadedTier, isNull);
        expect(runtime.unloadCount, 1);
        expect(await db.getSetting(SettingsKeys.localModelLoraScale), '0.80');

        await service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(runtime.loraScales.last, 0.8);

        await service.setLoraEnabled(false);
        expect(service.state.loraEnabled, isFalse);
        expect(service.state.loadedTier, isNull);
        expect(runtime.unloadCount, 2);
        expect(
          await db.getSetting(SettingsKeys.localModelLoraEnabled),
          'false',
        );

        await service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(runtime.loraPaths.last, isNull);
        expect(runtime.loraScales.last, 0.8);

        await service.setLoraScale(9);
        expect(service.state.loraScale, LocalModelCatalog.loraMaxScale);
        await service.setLoraScale(0);
        expect(service.state.loraScale, LocalModelCatalog.loraMinScale);
        service.dispose();
      },
    );

    test('initialize restores the adapter, enabled flag and scale', () async {
      final store = FakeLocalStore(installed: {LocalModelTier.standard})
        ..lora = const LocalLoraAdapter(
          fileName: 'food.gguf',
          path: '/lora/food.gguf',
          sizeBytes: 2048,
        );
      await db.setSetting(SettingsKeys.localModelLoraEnabled, 'false');
      await db.setSetting(SettingsKeys.localModelLoraScale, '0.70');
      final service = makeLocalModelService(db, store: store);

      await service.initialize();

      expect(store.locateLoraCalls, 1);
      expect(service.state.loraAdapter?.path, '/lora/food.gguf');
      expect(service.state.loraAdapter?.fileName, 'food.gguf');
      expect(service.state.loraEnabled, isFalse);
      expect(service.state.loraScale, 0.7);
      service.dispose();

      final clampedStore = FakeLocalStore()
        ..lora = const LocalLoraAdapter(
          fileName: 'food.gguf',
          path: '/lora/food.gguf',
          sizeBytes: 2048,
        );
      await db.setSetting(SettingsKeys.localModelLoraScale, '9');
      final clamped = makeLocalModelService(db, store: clampedStore);
      await clamped.initialize();
      expect(clamped.state.loraScale, LocalModelCatalog.loraMaxScale);
      clamped.dispose();

      await db.setSetting(SettingsKeys.localModelLoraScale, 'not-a-number');
      final fallback = makeLocalModelService(db, store: clampedStore);
      await fallback.initialize();
      expect(fallback.state.loraScale, LocalModelCatalog.loraDefaultScale);
      fallback.dispose();
    });

    test('removeLora unloads, deletes files and resets preferences', () async {
      final runtime = FakeLocalRuntime();
      final store = FakeLocalStore(installed: {LocalModelTier.standard});
      final service = makeLocalModelService(db, runtime: runtime, store: store);
      await service.importLora(_loraImport());
      await service.setLoraScale(0.6);
      await service.setLoraEnabled(false);
      await service.setLoraEnabled(true);
      await service.complete(
        tier: LocalModelTier.standard,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );
      final unloadsBefore = runtime.unloadCount;

      await service.removeLora();

      expect(runtime.unloadCount, unloadsBefore + 1);
      expect(store.removeLoraCalls, 1);
      expect(service.state.loraAdapter, isNull);
      expect(service.state.loraEnabled, isTrue);
      expect(service.state.loraScale, LocalModelCatalog.loraDefaultScale);
      expect(service.state.loadedTier, isNull);
      expect(await db.getSetting(SettingsKeys.localModelLoraEnabled), '');
      expect(await db.getSetting(SettingsKeys.localModelLoraScale), '');
      service.dispose();
    });

    test(
      'LoRA preferences reject invalid state and active downloads',
      () async {
        final store = FakeLocalStore(installed: {LocalModelTier.lite});
        final service = makeLocalModelService(db, store: store);
        await service.initialize();

        await expectLater(
          service.setLoraEnabled(false),
          throwsA(
            isA<LocalModelException>().having(
              (e) => e.message,
              'message',
              '尚未导入 LoRA 适配器',
            ),
          ),
        );
        await expectLater(
          service.setLoraScale(0.5),
          throwsA(isA<LocalModelException>()),
        );

        await service.importLora(_loraImport());
        store.downloadGate = Completer<void>();
        final download = service.download(LocalModelTier.standard);
        await Future<void>.delayed(Duration.zero);

        await expectLater(
          service.importLora(_loraImport(name: 'other.gguf')),
          throwsA(
            isA<LocalModelException>().having(
              (e) => e.message,
              'message',
              contains('下载中'),
            ),
          ),
        );
        await expectLater(
          service.setLoraEnabled(false),
          throwsA(
            isA<LocalModelException>().having(
              (e) => e.message,
              'message',
              contains('下载中'),
            ),
          ),
        );
        await expectLater(
          service.setLoraScale(0.5),
          throwsA(
            isA<LocalModelException>().having(
              (e) => e.message,
              'message',
              contains('下载中'),
            ),
          ),
        );
        await expectLater(
          service.removeLora(),
          throwsA(
            isA<LocalModelException>().having(
              (e) => e.message,
              'message',
              contains('下载中'),
            ),
          ),
        );

        store.downloadGate!.complete();
        await download;
        service.dispose();
      },
    );

    test('NPU probe is reported and NPU accelerator persists', () async {
      final probed = <String?>[];
      Future<LocalNpuProbeResult> probe(String? dir) async {
        probed.add(dir);
        return const LocalNpuProbeResult(available: true, vendor: 'Qualcomm');
      }

      final store = FakeLocalStore(installed: {LocalModelTier.custom});
      final runtime = FakeLocalRuntime()
        ..activeDeviceValue = LocalModelDevice.npu;
      final service = makeLocalModelService(
        db,
        runtime: runtime,
        store: store,
        npuProbe: probe,
      );
      await service.initialize();
      expect(service.state.npuAvailable, isTrue);
      expect(service.state.npuVendor, 'Qualcomm');
      expect(service.state.npuProbeMessage, isNull);
      expect(probed, [null]);

      await service.setAccelerator(LocalModelAccelerator.npu);
      expect(service.state.accelerator, LocalModelAccelerator.npu);
      expect(
        await db.getSetting(SettingsKeys.localModelAccelerator),
        LocalModelAccelerator.npu.name,
      );

      await service.complete(
        tier: LocalModelTier.custom,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );
      expect(runtime.accelerators, [LocalModelAccelerator.npu]);
      expect(service.state.loadedDevice, LocalModelDevice.npu);
      expect(service.state.fellBackFromNpu, isFalse);
      expect(service.state.fellBackToCpu, isFalse);
      service.dispose();

      final restarted = makeLocalModelService(
        db,
        runtime: FakeLocalRuntime(),
        store: store,
        npuProbe: probe,
      );
      await restarted.initialize();
      expect(restarted.state.accelerator, LocalModelAccelerator.npu);
      restarted.dispose();
    });

    test(
      'passes the NPU dispatch directory and syncs fallback flags',
      () async {
        final runtime = FakeLocalRuntime()
          ..activeDeviceValue = LocalModelDevice.gpu
          ..fellBackFromNpuValue = true;
        final store = FakeLocalStore(installed: {LocalModelTier.custom})
          ..npuDispatch = const LocalNpuDispatch(
            directoryPath: '/models/npu',
            fileNames: ['libLiteRtDispatch_Qualcomm.so'],
            sizeBytes: 100,
          );
        await db.setSetting(
          SettingsKeys.localModelAccelerator,
          LocalModelAccelerator.npu.name,
        );
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
          npuProbe: (dir) async {
            return const LocalNpuProbeResult(
              available: true,
              vendor: 'Qualcomm',
            );
          },
        );

        await service.complete(
          tier: LocalModelTier.custom,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(runtime.accelerators, [LocalModelAccelerator.npu]);
        expect(runtime.npuDispatchDirs, ['/models/npu']);
        expect(service.state.loadedDevice, LocalModelDevice.gpu);
        expect(service.state.fellBackFromNpu, isTrue);
        expect(service.state.fellBackToCpu, isFalse);

        runtime.activeDeviceAfterComplete = LocalModelDevice.cpu;
        runtime.fellBackToCpuAfterComplete = true;
        runtime.fellBackFromNpuAfterComplete = true;
        await service.complete(
          tier: LocalModelTier.custom,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(service.state.loadedDevice, LocalModelDevice.cpu);
        expect(service.state.fellBackToCpu, isTrue);
        expect(service.state.fellBackFromNpu, isTrue);
        service.dispose();
      },
    );

    test('importNpuLibrary saves, probes, unloads and removes', () async {
      final runtime = FakeLocalRuntime()
        ..activeDeviceValue = LocalModelDevice.npu;
      final store = FakeLocalStore(installed: {LocalModelTier.custom});
      final probed = <String?>[];
      Future<LocalNpuProbeResult> probe(String? dir) async {
        probed.add(dir);
        if (dir == null) {
          return const LocalNpuProbeResult(
            available: false,
            reason: '未找到厂商 NPU 运行库',
          );
        }
        return const LocalNpuProbeResult(available: true, vendor: 'Qualcomm');
      }

      final service = makeLocalModelService(
        db,
        runtime: runtime,
        store: store,
        npuProbe: probe,
      );
      await db.setSetting(
        SettingsKeys.localModelAccelerator,
        LocalModelAccelerator.npu.name,
      );
      await service.initialize();
      expect(service.state.npuAvailable, isFalse);
      expect(service.state.npuProbeMessage, '未找到厂商 NPU 运行库');
      await service.complete(
        tier: LocalModelTier.custom,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );
      expect(service.state.loadedTier, LocalModelTier.custom);

      await service.importNpuLibrary(_npuImport());
      expect(store.savedNpuNames, ['libLiteRtDispatch_Qualcomm.so']);
      expect(store.savedNpuSizes, [2048]);
      expect(
        service.state.npuDispatch?.primaryFileName,
        'libLiteRtDispatch_Qualcomm.so',
      );
      expect(service.state.npuAvailable, isTrue);
      expect(service.state.npuVendor, 'Qualcomm');
      expect(service.state.npuProbeMessage, isNull);
      expect(probed.last, '/models/npu');
      expect(service.state.loadedTier, isNull);
      expect(runtime.unloadCount, 1);

      await service.removeNpuLibrary();
      expect(store.removeNpuCalls, 1);
      expect(service.state.npuDispatch, isNull);
      expect(service.state.npuAvailable, isFalse);
      expect(service.state.npuProbeMessage, '未找到厂商 NPU 运行库');
      expect(probed.last, isNull);
      service.dispose();
    });

    test('importNpuLibrary validates files and maps failures', () async {
      final store = FakeLocalStore();
      final service = makeLocalModelService(db, store: store);
      await service.initialize();

      await expectLater(
        service.importNpuLibrary(_npuImport(name: 'not-a-library.txt')),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('.so'),
          ),
        ),
      );
      expect(store.savedNpuNames, isEmpty);

      store.saveNpuFailure = LocalModelException(
        '文件不是有效的 Android 原生库（ELF .so）',
      );
      await expectLater(
        service.importNpuLibrary(_npuImport()),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('ELF'),
          ),
        ),
      );
      expect(service.state.npuDispatch, isNull);

      store.saveNpuFailure = Exception('No space left on device');
      await expectLater(
        service.importNpuLibrary(_npuImport()),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('存储空间不足'),
          ),
        ),
      );
      service.dispose();
    });

    test(
      'performance mode defaults to balanced, persists and unloads',
      () async {
        final runtime = FakeLocalRuntime()
          ..activeDeviceValue = LocalModelDevice.gpu;
        final store = FakeLocalStore(installed: {LocalModelTier.standard});
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );

        await service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(
          service.state.performanceMode,
          LocalModelPerformanceMode.balanced,
        );
        expect(runtime.performanceModes, [LocalModelPerformanceMode.balanced]);

        await service.setPerformanceMode(LocalModelPerformanceMode.performance);
        expect(
          service.state.performanceMode,
          LocalModelPerformanceMode.performance,
        );
        expect(service.state.loadedTier, isNull);
        expect(runtime.unloadCount, 1);
        expect(
          await db.getSetting(SettingsKeys.localModelPerformance),
          LocalModelPerformanceMode.performance.name,
        );

        await service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(
          runtime.performanceModes.last,
          LocalModelPerformanceMode.performance,
        );
        service.dispose();

        final restarted = makeLocalModelService(
          db,
          runtime: FakeLocalRuntime(),
          store: store,
        );
        await restarted.initialize();
        expect(
          restarted.state.performanceMode,
          LocalModelPerformanceMode.performance,
        );
        restarted.dispose();
      },
    );

    test('performance mode and NPU imports reject active downloads', () async {
      final store = FakeLocalStore()..downloadGate = Completer<void>();
      final service = makeLocalModelService(db, store: store);
      await service.initialize();
      final download = service.download(LocalModelTier.standard);
      await Future<void>.delayed(Duration.zero);

      await expectLater(
        service.setPerformanceMode(LocalModelPerformanceMode.performance),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('下载中'),
          ),
        ),
      );
      await expectLater(
        service.importNpuLibrary(_npuImport()),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('下载中'),
          ),
        ),
      );
      await expectLater(
        service.removeNpuLibrary(),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('下载中'),
          ),
        ),
      );
      expect(service.state.performanceMode, LocalModelPerformanceMode.balanced);
      expect(store.savedNpuNames, isEmpty);

      store.downloadGate!.complete();
      await download;
      service.dispose();
    });

    test('downloadLoraPreset downloads, enables and applies the text LoRA to the 2B tier', () async {
      final runtime = FakeLocalRuntime();
      final store = FakeLocalStore(
        installed: {LocalModelTier.standard, LocalModelTier.custom},
      );
      final service = makeLocalModelService(db, runtime: runtime, store: store);
      final preset = LocalModelCatalog.textLora;
      await service.setDownloadSource(LocalModelDownloadSource.huggingFace);
      await service.complete(
        tier: LocalModelTier.standard,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );
      expect(service.state.loadedTier, LocalModelTier.standard);

      store.loraDownloadGate = Completer<void>();
      final pending = service.downloadLoraPreset(preset);
      await Future<void>.delayed(Duration.zero);

      expect(service.state.isDownloading, isTrue);
      expect(service.state.isDownloadingLora, isTrue);
      expect(service.state.isDownloadingLoraPreset(preset), isTrue);
      expect(service.state.loraDownloadFraction, closeTo(0.25, 0.001));
      expect(service.state.loraDownloadReceivedBytes, preset.sizeBytes ~/ 4);
      expect(service.state.loraDownloadTotalBytes, preset.sizeBytes);
      await expectLater(
        service.download(LocalModelTier.vision),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('LoRA 适配器下载中'),
          ),
        ),
      );
      await expectLater(
        service.importLora(_loraImport(name: 'other.gguf')),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('LoRA 下载中'),
          ),
        ),
      );
      await expectLater(
        service.setAccelerator(LocalModelAccelerator.cpu),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            'LoRA 下载中，请等待完成或取消后再切换加速方式',
          ),
        ),
      );
      await expectLater(
        service.setPerformanceMode(LocalModelPerformanceMode.performance),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            'LoRA 下载中，请等待完成或取消后再切换性能模式',
          ),
        ),
      );
      await expectLater(
        service.importNpuLibrary(_npuImport()),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            'LoRA 下载中，请等待完成或取消后再导入 NPU 运行库',
          ),
        ),
      );
      await expectLater(
        service.removeNpuLibrary(),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            'LoRA 下载中，请等待完成或取消后再移除 NPU 运行库',
          ),
        ),
      );
      expect(service.state.performanceMode, LocalModelPerformanceMode.balanced);
      expect(store.savedNpuNames, isEmpty);

      store.loraDownloadGate!.complete();
      await pending;

      expect(service.state.isDownloading, isFalse);
      expect(service.state.downloadingLoraId, isNull);
      expect(service.state.isLoraPresetInstalled(preset), isTrue);
      expect(service.state.loraAdapter?.fileName, preset.file.fileName);
      expect(service.state.loraAdapter?.sizeBytes, preset.sizeBytes);
      expect(service.state.loraAdapter?.presetId, preset.id);
      expect(service.state.loraEnabled, isTrue);
      expect(service.state.isLoraActive, isTrue);
      expect(service.state.loadedTier, isNull);
      expect(runtime.unloadCount, 1);
      expect(store.downloadLoraCalls, [preset.id]);
      expect(store.downloadLoraSources, [LocalModelDownloadSource.huggingFace]);
      expect(await db.getSetting(SettingsKeys.localModelLoraEnabled), 'true');
      expect(await db.getSetting(SettingsKeys.localModelLoraScale), '1.00');

      await service.downloadLoraPreset(preset);
      expect(store.downloadLoraCalls, [preset.id]);

      await service.complete(
        tier: LocalModelTier.standard,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );
      expect(runtime.loraPaths.last, '/models/lora/lora_adapter.gguf');

      await service.complete(
        tier: LocalModelTier.custom,
        messages: const [LocalPromptMessage.user('米饭')],
        maxTokens: 10,
      );
      expect(runtime.loraPaths.last, isNull);
      service.dispose();
    });

    test(
      'cancelling a LoRA preset download keeps the previous adapter',
      () async {
        final runtime = FakeLocalRuntime();
        final store = FakeLocalStore(installed: {LocalModelTier.standard});
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );
        await service.importLora(_loraImport(name: 'first.gguf'));
        await service.complete(
          tier: LocalModelTier.standard,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        final unloadsBefore = runtime.unloadCount;

        store.loraDownloadGate = Completer<void>();
        final pending = service.downloadLoraPreset(LocalModelCatalog.textLora);
        await Future<void>.delayed(Duration.zero);
        expect(service.state.isDownloadingLora, isTrue);

        service.cancelDownload();
        store.loraDownloadGate!.complete();
        await pending;

        expect(service.state.isDownloading, isFalse);
        expect(service.state.downloadingLoraId, isNull);
        expect(service.state.loraDownloadProgress, 0);
        expect(service.state.loraDownloadReceivedBytes, 0);
        expect(service.state.loraDownloadTotalBytes, 0);
        expect(service.state.downloadError, isNull);
        expect(service.state.loraAdapter?.fileName, 'first.gguf');
        expect(service.state.loraAdapter?.presetId, isNull);
        expect(service.state.loadedTier, LocalModelTier.standard);
        expect(runtime.unloadCount, unloadsBefore);
        expect(await db.getSetting(SettingsKeys.localModelLoraEnabled), 'true');
        service.dispose();
      },
    );

    test(
      'failed LoRA preset download surfaces the error and clears it',
      () async {
        final store = FakeLocalStore();
        final service = makeLocalModelService(db, store: store);
        await service.initialize();

        store.loraDownloadFailure = LocalModelException('模型文件校验失败，请重试下载');
        await expectLater(
          service.downloadLoraPreset(LocalModelCatalog.textLora),
          throwsA(
            isA<LocalModelException>().having(
              (e) => e.message,
              'message',
              '模型文件校验失败，请重试下载',
            ),
          ),
        );
        expect(service.state.isDownloadingLora, isFalse);
        expect(service.state.loraAdapter, isNull);
        expect(service.state.downloadError, '模型文件校验失败，请重试下载');

        store.loraDownloadFailure = Exception('Connection reset by peer');
        await expectLater(
          service.downloadLoraPreset(LocalModelCatalog.textLora),
          throwsA(
            isA<LocalModelException>().having(
              (e) => e.message,
              'message',
              'LoRA 适配器下载失败，请检查网络后重试',
            ),
          ),
        );
        expect(service.state.downloadError, 'LoRA 适配器下载失败，请检查网络后重试');

        store.loraDownloadFailure = null;
        await service.downloadLoraPreset(LocalModelCatalog.textLora);
        expect(service.state.downloadError, isNull);
        expect(
          service.state.isLoraPresetInstalled(LocalModelCatalog.textLora),
          isTrue,
        );
        service.dispose();
      },
    );

    test('unsupported device blocks downloading a LoRA preset', () async {
      final store = FakeLocalStore();
      final service = makeLocalModelService(
        db,
        store: store,
        platform: const LocalModelPlatformSupport(
          supported: false,
          reason: '暂不支持 32 位设备',
        ),
      );
      await service.initialize();

      await expectLater(
        service.downloadLoraPreset(LocalModelCatalog.textLora),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('暂不支持 32 位设备'),
          ),
        ),
      );
      expect(store.downloadLoraCalls, isEmpty);
      service.dispose();
    });

    test('initialize restores the preset id of a downloaded adapter', () async {
      final preset = LocalModelCatalog.textLora;
      final store = FakeLocalStore()
        ..lora = LocalLoraAdapter(
          fileName: preset.file.fileName,
          path: '/lora/lora_adapter.gguf',
          sizeBytes: preset.sizeBytes,
          presetId: preset.id,
        );
      final service = makeLocalModelService(db, store: store);

      await service.initialize();

      expect(service.state.isLoraPresetInstalled(preset), isTrue);
      expect(service.state.loraAdapter?.presetId, preset.id);
      service.dispose();
    });

    test(
      'vision tier downloads, loads its projector and ignores custom LoRA',
      () async {
        final runtime = FakeLocalRuntime();
        final store = FakeLocalStore();
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
        );
        await service.importLora(_loraImport());

        await service.download(LocalModelTier.vision);

        expect(service.state.isInstalled(LocalModelTier.vision), isTrue);
        expect(service.state.selectedTier, LocalModelTier.vision);
        expect(store.downloadCalls, [LocalModelTier.vision]);

        await service.complete(
          tier: LocalModelTier.vision,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );
        expect(runtime.loadedTiers, [LocalModelTier.vision]);
        expect(
          runtime.loadedPaths.single,
          '/models/QingKa-Food-Vision-2B-Q4_K_M.gguf',
        );
        expect(
          runtime.projectorPaths.single,
          '/models/QingKa-Food-Vision-2B-mmproj-F16.gguf',
        );
        expect(runtime.loraPaths.single, isNull);
        service.dispose();
      },
    );

    test(
      'adaptNpu detects the chip, downloads the runtime and enables NPU-first',
      () async {
        const info = LocalDeviceInfo(
          manufacturer: 'Xiaomi',
          model: '23116PN5BC',
          socManufacturer: 'QTI',
          socModel: 'SM8650',
          boardPlatform: 'kalama',
          hardware: 'qcom',
          sdkInt: 34,
        );
        final runtime = FakeLocalRuntime()
          ..activeDeviceValue = LocalModelDevice.npu;
        final store = FakeLocalStore(installed: {LocalModelTier.custom});
        final probed = <String?>[];
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
          npuProbe: (dir) async {
            probed.add(dir);
            return availableNpuProbe(dir);
          },
          deviceInfoProbe: () async => info,
        );
        await service.initialize();
        expect(service.state.deviceInfo?.chipLabel, '高通骁龙 SM8650');
        expect(
          service.state.npuRuntimeSpec,
          same(LocalModelCatalog.npuQualcomm),
        );
        await service.complete(
          tier: LocalModelTier.custom,
          messages: const [LocalPromptMessage.user('米饭')],
          maxTokens: 10,
        );

        await service.adaptNpu();

        expect(store.downloadNpuCalls, [LocalModelCatalog.npuQualcomm]);
        expect(store.downloadNpuHexagons, ['v75']);
        expect(
          service.state.npuDispatch?.fileNames,
          containsAll([
            'libLiteRtDispatch_Qualcomm.so',
            'libLiteRtCompilerPlugin_Qualcomm.so',
            'libQnnHtpV75Skel.so',
          ]),
        );
        expect(service.state.npuAvailable, isTrue);
        expect(service.state.npuVendor, 'Qualcomm');
        expect(service.state.npuDownloading, isFalse);
        expect(service.state.npuDownloadProgress, 1);
        expect(
          service.state.npuDownloadTotalBytes,
          LocalModelCatalog.npuQualcomm.totalDownloadBytes,
        );
        expect(service.state.accelerator, LocalModelAccelerator.npu);
        expect(
          await db.getSetting(SettingsKeys.localModelAccelerator),
          LocalModelAccelerator.npu.name,
        );
        expect(probed.last, '/models/npu');
        expect(runtime.unloadCount, 1);
        expect(service.state.loadedTier, isNull);
        service.dispose();
      },
    );

    test(
      'adaptNpu enables NPU-first when the runtime is already available',
      () async {
        final runtime = FakeLocalRuntime()
          ..activeDeviceValue = LocalModelDevice.npu;
        final store = FakeLocalStore(installed: {LocalModelTier.custom})
          ..npuDispatch = const LocalNpuDispatch(
            directoryPath: '/models/npu',
            fileNames: ['libLiteRtDispatch_Qualcomm.so'],
            sizeBytes: 461880,
          );
        final service = makeLocalModelService(
          db,
          runtime: runtime,
          store: store,
          npuProbe: (dir) async =>
              const LocalNpuProbeResult(available: true, vendor: 'Qualcomm'),
          deviceInfoProbe: () async => const LocalDeviceInfo(
            socManufacturer: 'Qualcomm',
            socModel: 'SM8650',
          ),
        );
        await service.initialize();
        expect(service.state.accelerator, LocalModelAccelerator.auto);

        await service.adaptNpu();

        expect(store.downloadNpuCalls, isEmpty);
        expect(service.state.accelerator, LocalModelAccelerator.npu);
        expect(
          await db.getSetting(SettingsKeys.localModelAccelerator),
          LocalModelAccelerator.npu.name,
        );
        service.dispose();
      },
    );

    test('adaptNpu keeps GPU acceleration for unsupported chips', () async {
      final store = FakeLocalStore();
      final service = makeLocalModelService(
        db,
        store: store,
        deviceInfoProbe: () async => const LocalDeviceInfo(
          manufacturer: 'samsung',
          socManufacturer: 'samsung',
          socModel: 's5e9945',
        ),
      );
      await service.initialize();

      await expectLater(
        service.adaptNpu(),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('自动使用 GPU 加速'),
          ),
        ),
      );
      expect(store.downloadNpuCalls, isEmpty);
      expect(service.state.accelerator, LocalModelAccelerator.auto);

      service.dispose();
    });

    test(
      'adaptNpu reports Tensor OS requirements without downloading',
      () async {
        final store = FakeLocalStore();
        final service = makeLocalModelService(
          db,
          store: store,
          deviceInfoProbe: () async => const LocalDeviceInfo(
            socManufacturer: 'Google',
            socModel: 'Tensor G4',
            boardPlatform: 'zumapro',
            sdkInt: 35,
          ),
        );
        await service.initialize();

        await expectLater(
          service.adaptNpu(),
          throwsA(
            isA<LocalModelException>().having(
              (e) => e.message,
              'message',
              allOf(contains('Android 16'), contains('GPU')),
            ),
          ),
        );
        expect(store.downloadNpuCalls, isEmpty);
        service.dispose();
      },
    );

    test('adaptNpu cancellation and failures reset download state', () async {
      final store = FakeLocalStore();
      final service = makeLocalModelService(
        db,
        store: store,
        npuProbe: (dir) async => availableNpuProbe(dir),
        deviceInfoProbe: () async =>
            const LocalDeviceInfo(socManufacturer: 'QTI', socModel: 'SM8650'),
      );
      await service.initialize();

      store.npuDownloadGate = Completer<void>();
      final pending = service.adaptNpu();
      await Future<void>.delayed(Duration.zero);
      expect(service.state.isDownloadingNpu, isTrue);
      expect(service.state.isDownloading, isTrue);

      service.cancelDownload();
      store.npuDownloadGate!.complete();
      await pending;

      expect(service.state.isDownloadingNpu, isFalse);
      expect(service.state.npuDownloadProgress, 0);
      expect(service.state.npuDownloadReceivedBytes, 0);
      expect(service.state.npuDownloadTotalBytes, 0);
      expect(service.state.downloadError, isNull);
      expect(service.state.accelerator, LocalModelAccelerator.auto);

      store.npuDownloadGate = null;
      store.npuDownloadFailure = LocalModelException('NPU 运行库文件校验失败，请重试下载');
      await expectLater(
        service.adaptNpu(),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            'NPU 运行库文件校验失败，请重试下载',
          ),
        ),
      );
      expect(service.state.npuDownloading, isFalse);
      expect(service.state.downloadError, 'NPU 运行库文件校验失败，请重试下载');

      store.npuDownloadFailure = Exception('Connection reset by peer');
      await expectLater(
        service.adaptNpu(),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            'NPU 运行库下载失败，请检查网络后重试',
          ),
        ),
      );
      expect(service.state.downloadError, 'NPU 运行库下载失败，请检查网络后重试');
      service.dispose();
    });

    test('NPU download blocks other downloads and switches', () async {
      final store = FakeLocalStore();
      final service = makeLocalModelService(
        db,
        store: store,
        npuProbe: (dir) async => availableNpuProbe(dir),
        deviceInfoProbe: () async =>
            const LocalDeviceInfo(socManufacturer: 'QTI', socModel: 'SM8650'),
      );
      await service.initialize();
      store.npuDownloadGate = Completer<void>();
      final pending = service.adaptNpu();
      await Future<void>.delayed(Duration.zero);
      expect(service.state.isDownloadingNpu, isTrue);

      await expectLater(
        service.download(LocalModelTier.standard),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('NPU 运行库下载中'),
          ),
        ),
      );
      await expectLater(
        service.downloadLoraPreset(LocalModelCatalog.visionTextLora),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('NPU 运行库下载中'),
          ),
        ),
      );
      await expectLater(
        service.setAccelerator(LocalModelAccelerator.auto),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            'NPU 运行库下载中，请等待完成或取消后再切换加速方式',
          ),
        ),
      );
      await expectLater(
        service.importNpuLibrary(_npuImport()),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            'NPU 运行库下载中，请等待完成或取消后再导入 NPU 运行库',
          ),
        ),
      );

      store.npuDownloadGate!.complete();
      await pending;
      expect(service.state.isDownloadingNpu, isFalse);
      service.dispose();
    });

    test(
      'downloading the vision text LoRA preset pins its preset id',
      () async {
        final store = FakeLocalStore(installed: {LocalModelTier.standard});
        final service = makeLocalModelService(db, store: store);
        await service.initialize();

        await service.downloadLoraPreset(LocalModelCatalog.visionTextLora);

        expect(store.downloadLoraCalls, [LocalModelCatalog.visionTextLora.id]);
        expect(
          service.state.isLoraPresetInstalled(LocalModelCatalog.visionTextLora),
          isTrue,
        );
        expect(
          service.state.loraAdapter?.fileName,
          'QingKa-Food-Vision-Text-LoRA-F16.gguf',
        );
        service.dispose();
      },
    );
  });
}
