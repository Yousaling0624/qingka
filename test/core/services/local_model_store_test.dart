import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/services/local_model_runtime.dart';
import 'package:qingka/core/services/local_model_store.dart';

const _ggufMagic = [0x47, 0x55, 0x47, 0x46];
const _elfMagic = [0x7f, 0x45, 0x4c, 0x46];

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('qingka_lora_store_test');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  LlamadartModelStore makeStore() =>
      LlamadartModelStore(directoryProvider: () async => root);

  test('saves, locates and removes a valid GGUF LoRA adapter', () async {
    final store = makeStore();
    final bytes = <int>[..._ggufMagic, 3, 0, 0, 0, 1, 2, 3];

    final adapter = await store.saveLora(
      fileName: 'food-lora.gguf',
      expectedBytes: bytes.length,
      openRead: () => Stream<List<int>>.value(bytes),
    );

    expect(adapter.fileName, 'food-lora.gguf');
    expect(adapter.sizeBytes, bytes.length);
    expect(adapter.path, endsWith('lora_adapter.gguf'));
    expect(await File(adapter.path).readAsBytes(), bytes);
    expect(await File('${adapter.path}.tmp').exists(), isFalse);

    final located = await store.locateLora();
    expect(located, isNotNull);
    expect(located!.path, adapter.path);
    expect(located.fileName, 'food-lora.gguf');
    expect(located.sizeBytes, bytes.length);

    await store.removeLora();
    expect(await store.locateLora(), isNull);
    expect(await File(adapter.path).exists(), isFalse);
  });

  test('streams chunks and counts bytes when the size is unknown', () async {
    final store = makeStore();

    final adapter = await store.saveLora(
      fileName: 'chunked.gguf',
      openRead: () => Stream<List<int>>.fromIterable([
        const [0x47, 0x55],
        const [0x47, 0x46],
        const [1, 2, 3],
      ]),
    );

    expect(adapter.sizeBytes, 7);
    expect(adapter.fileName, 'chunked.gguf');
    expect((await store.locateLora())?.sizeBytes, 7);
  });

  test(
    'rejects invalid, empty and oversized files without replacing',
    () async {
      final store = makeStore();
      await store.saveLora(
        fileName: 'old.gguf',
        openRead: () => Stream<List<int>>.value(const [..._ggufMagic, 9]),
      );

      await expectLater(
        store.saveLora(
          fileName: 'bad.gguf',
          openRead: () => Stream<List<int>>.value(const [1, 2, 3, 4]),
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('GGUF'),
          ),
        ),
      );
      await expectLater(
        store.saveLora(
          fileName: 'empty.gguf',
          openRead: () => Stream<List<int>>.value(const <int>[]),
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('为空'),
          ),
        ),
      );
      await expectLater(
        store.saveLora(
          fileName: 'empty.gguf',
          expectedBytes: 0,
          openRead: () => Stream<List<int>>.value(const <int>[]),
        ),
        throwsA(isA<LocalModelException>()),
      );
      await expectLater(
        store.saveLora(
          fileName: 'huge.gguf',
          expectedBytes: LocalModelCatalog.loraMaxBytes + 1,
          openRead: () => Stream<List<int>>.value(_ggufMagic),
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('过大'),
          ),
        ),
      );

      final located = await store.locateLora();
      expect(located?.fileName, 'old.gguf');
      expect(await File(located!.path).readAsBytes(), [..._ggufMagic, 9]);
      final loraDir = Directory(
        '${root.path}${Platform.pathSeparator}local_models'
        '${Platform.pathSeparator}lora',
      );
      final names = loraDir
          .listSync()
          .map((entity) => entity.path.split(Platform.pathSeparator).last)
          .toList();
      expect(names, isNot(contains('lora_adapter.gguf.tmp')));
    },
  );

  test('stream failure keeps the previous adapter and cleans up', () async {
    final store = makeStore();
    await store.saveLora(
      fileName: 'old.gguf',
      openRead: () => Stream<List<int>>.value(const [..._ggufMagic, 7]),
    );

    Stream<List<int>> failingStream() async* {
      yield _ggufMagic;
      throw Exception('read failed');
    }

    await expectLater(
      store.saveLora(fileName: 'broken.gguf', openRead: failingStream),
      throwsA(
        isA<LocalModelException>().having(
          (e) => e.message,
          'message',
          contains('保存 LoRA 适配器失败'),
        ),
      ),
    );

    final located = await store.locateLora();
    expect(located?.fileName, 'old.gguf');
    expect(await File(located!.path).readAsBytes(), [..._ggufMagic, 7]);
    final loraDir = Directory(
      '${root.path}${Platform.pathSeparator}local_models'
      '${Platform.pathSeparator}lora',
    );
    final names = loraDir
        .listSync()
        .map((entity) => entity.path.split(Platform.pathSeparator).last)
        .toList();
    expect(names, isNot(contains('lora_adapter.gguf.tmp')));
  });

  test('saves, locates and removes NPU runtime libraries', () async {
    final store = makeStore();
    final bytes = <int>[..._elfMagic, 1, 2, 3];

    final dispatch = await store.saveNpuLibrary(
      fileName: 'libLiteRtDispatch_Qualcomm.so',
      expectedBytes: bytes.length,
      openRead: () => Stream<List<int>>.value(bytes),
    );

    expect(dispatch.directoryPath, endsWith('npu'));
    expect(dispatch.fileNames, ['libLiteRtDispatch_Qualcomm.so']);
    expect(dispatch.primaryFileName, 'libLiteRtDispatch_Qualcomm.so');
    expect(dispatch.hasDispatcher, isTrue);
    expect(dispatch.sizeBytes, bytes.length);
    final saved = File(
      '${dispatch.directoryPath}${Platform.pathSeparator}'
      'libLiteRtDispatch_Qualcomm.so',
    );
    expect(await saved.readAsBytes(), bytes);

    final located = await store.locateNpuDispatch();
    expect(located?.fileNames, ['libLiteRtDispatch_Qualcomm.so']);
    expect(located?.sizeBytes, bytes.length);

    await store.removeNpuDispatch();
    expect(await store.locateNpuDispatch(), isNull);
    expect(await saved.exists(), isFalse);
  });

  test(
    'importing a new dispatcher replaces the previous vendor dispatcher',
    () async {
      final store = makeStore();
      await store.saveNpuLibrary(
        fileName: 'libLiteRtDispatch_Qualcomm.so',
        openRead: () => Stream<List<int>>.value(const [..._elfMagic, 1]),
      );
      await store.saveNpuLibrary(
        fileName: 'libLiteRtCompilerPlugin_Qualcomm.so',
        openRead: () => Stream<List<int>>.value(const [..._elfMagic, 2]),
      );
      var located = await store.locateNpuDispatch();
      expect(located?.fileNames, [
        'libLiteRtCompilerPlugin_Qualcomm.so',
        'libLiteRtDispatch_Qualcomm.so',
      ]);
      expect(located?.hasDispatcher, isTrue);

      await store.saveNpuLibrary(
        fileName: 'libLiteRtDispatch_MediaTek.so',
        openRead: () => Stream<List<int>>.value(const [..._elfMagic, 3, 4]),
      );
      located = await store.locateNpuDispatch();
      expect(located?.fileNames, [
        'libLiteRtCompilerPlugin_Qualcomm.so',
        'libLiteRtDispatch_MediaTek.so',
      ]);
      expect(located?.primaryFileName, 'libLiteRtDispatch_MediaTek.so');
      expect(
        await File(
          '${located!.directoryPath}${Platform.pathSeparator}'
          'libLiteRtDispatch_Qualcomm.so',
        ).exists(),
        isFalse,
      );
    },
  );

  test(
    'rejects invalid NPU libraries without replacing the previous one',
    () async {
      final store = makeStore();
      await store.saveNpuLibrary(
        fileName: 'libLiteRtDispatch_Qualcomm.so',
        openRead: () => Stream<List<int>>.value(const [..._elfMagic, 9]),
      );

      await expectLater(
        store.saveNpuLibrary(
          fileName: 'libLiteRtDispatch_Bad.so',
          openRead: () => Stream<List<int>>.value(const [1, 2, 3, 4]),
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('ELF'),
          ),
        ),
      );
      await expectLater(
        store.saveNpuLibrary(
          fileName: 'libLiteRtDispatch_Empty.so',
          openRead: () => Stream<List<int>>.value(const <int>[]),
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('为空'),
          ),
        ),
      );
      await expectLater(
        store.saveNpuLibrary(
          fileName: 'libLiteRtDispatch_Huge.so',
          expectedBytes: LocalModelCatalog.npuLibraryMaxBytes + 1,
          openRead: () => Stream<List<int>>.value(_elfMagic),
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('过大'),
          ),
        ),
      );
      await expectLater(
        store.saveNpuLibrary(
          fileName: 'not-a-library.txt',
          openRead: () => Stream<List<int>>.value(_elfMagic),
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('.so'),
          ),
        ),
      );

      Stream<List<int>> failingStream() async* {
        yield _elfMagic;
        throw Exception('read failed');
      }

      await expectLater(
        store.saveNpuLibrary(
          fileName: 'libLiteRtDispatch_Broken.so',
          openRead: failingStream,
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('保存 NPU 运行库失败'),
          ),
        ),
      );

      final located = await store.locateNpuDispatch();
      expect(located?.fileNames, ['libLiteRtDispatch_Qualcomm.so']);
      expect(
        await File(
          '${located!.directoryPath}${Platform.pathSeparator}'
          'libLiteRtDispatch_Qualcomm.so',
        ).readAsBytes(),
        [..._elfMagic, 9],
      );
      final names = Directory(located.directoryPath)
          .listSync()
          .map((entity) => entity.path.split(Platform.pathSeparator).last)
          .toList();
      expect(names, ['libLiteRtDispatch_Qualcomm.so']);
    },
  );
}
