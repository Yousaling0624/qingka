import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/services/local_model_runtime.dart';
import 'package:qingka/core/services/local_model_store.dart';

const _ggufMagic = [0x47, 0x55, 0x47, 0x46];
const _elfMagic = [0x7f, 0x45, 0x4c, 0x46];
const _elfAarch64 = [
  0x7f,
  0x45,
  0x4c,
  0x46,
  2,
  1,
  1,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  3,
  0,
  0xb7,
  0,
];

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
    final bytes = <int>[..._elfAarch64, 1, 2, 3];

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
        openRead: () => Stream<List<int>>.value(const [..._elfAarch64, 1]),
      );
      await store.saveNpuLibrary(
        fileName: 'libLiteRtCompilerPlugin_Qualcomm.so',
        openRead: () => Stream<List<int>>.value(const [..._elfAarch64, 2]),
      );
      var located = await store.locateNpuDispatch();
      expect(located?.fileNames, [
        'libLiteRtCompilerPlugin_Qualcomm.so',
        'libLiteRtDispatch_Qualcomm.so',
      ]);
      expect(located?.hasDispatcher, isTrue);

      await store.saveNpuLibrary(
        fileName: 'libLiteRtDispatch_MediaTek.so',
        openRead: () => Stream<List<int>>.value(const [..._elfAarch64, 3, 4]),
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
        openRead: () => Stream<List<int>>.value(const [..._elfAarch64, 9]),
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
          openRead: () => Stream<List<int>>.value(_elfAarch64),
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
          openRead: () => Stream<List<int>>.value(_elfAarch64),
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
        yield _elfAarch64;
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
        [..._elfAarch64, 9],
      );
      final names = Directory(located.directoryPath)
          .listSync()
          .map((entity) => entity.path.split(Platform.pathSeparator).last)
          .toList();
      expect(names, ['libLiteRtDispatch_Qualcomm.so']);
    },
  );

  test('rejects non-AArch64, 32-bit and big-endian NPU libraries', () async {
    final store = makeStore();
    final x86Header = [..._elfAarch64]..[18] = 62;
    final elf32Header = [..._elfAarch64]..[4] = 1;
    final bigEndianHeader = [..._elfAarch64]..[5] = 2;

    for (final header in [x86Header, elf32Header, bigEndianHeader, _elfMagic]) {
      await expectLater(
        store.saveNpuLibrary(
          fileName: 'libLiteRtDispatch_Wrong.so',
          openRead: () => Stream<List<int>>.value(header),
        ),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            anyOf(contains('AArch64'), contains('ELF')),
          ),
        ),
      );
    }
    expect(await store.locateNpuDispatch(), isNull);
  });

  test('extracts selected NPU runtime libraries from AAR archives', () async {
    final store = makeStore();
    // A tiny custom spec keeps the archive payload small while exercising the
    // exact archive-path lookup, size check, ELF validation and replacement.
    final dispatcher = [..._elfAarch64, 1, 2, 3];
    final plugin = [..._elfAarch64, 4, 5, 6];
    final v75 = [..._elfAarch64, 7, 8, 9];
    final v73 = [..._elfAarch64, 10, 11, 12];
    final spec = LocalNpuRuntimeSpec(
      vendor: LocalNpuVendor.qualcomm,
      displayName: '测试 NPU 运行库',
      description: '测试',
      archives: [
        LocalNpuArchive(
          file: const LocalModelFileSpec(
            fileName: 'runtime.aar',
            url: 'https://example.com/runtime.aar',
            mirrorUrl: 'https://example.com/runtime.aar',
            sizeBytes: 1,
            sha256: '0',
          ),
          entries: [
            LocalNpuLibraryEntry(
              archivePath: 'jni/arm64-v8a/libLiteRtDispatch_Test.so',
              fileName: 'libLiteRtDispatch_Test.so',
              sizeBytes: dispatcher.length,
            ),
            LocalNpuLibraryEntry(
              archivePath: 'jni/arm64-v8a/libLiteRtCompilerPlugin_Test.so',
              fileName: 'libLiteRtCompilerPlugin_Test.so',
              sizeBytes: plugin.length,
            ),
            LocalNpuLibraryEntry(
              archivePath: 'jni/arm64-v8a/libQnnHtpV75Stub.so',
              fileName: 'libQnnHtpV75Stub.so',
              sizeBytes: v75.length,
              hexagon: 'v75',
            ),
            LocalNpuLibraryEntry(
              archivePath: 'jni/arm64-v8a/libQnnHtpV73Stub.so',
              fileName: 'libQnnHtpV73Stub.so',
              sizeBytes: v73.length,
              hexagon: 'v73',
            ),
          ],
        ),
      ],
    );
    final archive = Archive()
      ..addFile(
        ArchiveFile.bytes(
          'jni/arm64-v8a/libLiteRtDispatch_Test.so',
          dispatcher,
        ),
      )
      ..addFile(
        ArchiveFile.bytes(
          'jni/arm64-v8a/libLiteRtCompilerPlugin_Test.so',
          plugin,
        ),
      )
      ..addFile(ArchiveFile.bytes('jni/arm64-v8a/libQnnHtpV75Stub.so', v75))
      ..addFile(ArchiveFile.bytes('jni/arm64-v8a/libQnnHtpV73Stub.so', v73));
    final zipPath = '${root.path}${Platform.pathSeparator}runtime.aar';
    await File(zipPath).writeAsBytes(ZipEncoder().encodeBytes(archive));

    final selected = spec.entriesForHexagon('v75');
    expect(selected.map((entry) => entry.fileName), [
      'libLiteRtDispatch_Test.so',
      'libLiteRtCompilerPlugin_Test.so',
      'libQnnHtpV75Stub.so',
    ]);

    final dispatch = await store.extractNpuRuntime(spec, [zipPath], selected);
    expect(dispatch.fileNames, [
      'libLiteRtCompilerPlugin_Test.so',
      'libLiteRtDispatch_Test.so',
      'libQnnHtpV75Stub.so',
    ]);
    expect(dispatch.sizeBytes, dispatcher.length + plugin.length + v75.length);
    expect(
      await File(
        '${dispatch.directoryPath}${Platform.pathSeparator}'
        'libQnnHtpV75Stub.so',
      ).readAsBytes(),
      v75,
    );
    expect(
      await File(
        '${dispatch.directoryPath}${Platform.pathSeparator}'
        'libQnnHtpV73Stub.so',
      ).exists(),
      isFalse,
    );
    // No temp files remain after a successful extraction.
    final names =
        Directory(dispatch.directoryPath)
            .listSync()
            .map((entity) => entity.path.split(Platform.pathSeparator).last)
            .toList()
          ..sort();
    expect(names, [
      'libLiteRtCompilerPlugin_Test.so',
      'libLiteRtDispatch_Test.so',
      'libQnnHtpV75Stub.so',
    ]);
  });

  test(
    'rejects missing, wrong-size and non-AArch64 NPU archive entries',
    () async {
      final store = makeStore();
      final valid = [..._elfAarch64, 1];
      final spec = LocalNpuRuntimeSpec(
        vendor: LocalNpuVendor.qualcomm,
        displayName: '测试 NPU 运行库',
        description: '测试',
        archives: [
          LocalNpuArchive(
            file: const LocalModelFileSpec(
              fileName: 'runtime.aar',
              url: 'https://example.com/runtime.aar',
              mirrorUrl: 'https://example.com/runtime.aar',
              sizeBytes: 1,
              sha256: '0',
            ),
            entries: [
              LocalNpuLibraryEntry(
                archivePath: 'jni/arm64-v8a/libLiteRtDispatch_Test.so',
                fileName: 'libLiteRtDispatch_Test.so',
                sizeBytes: valid.length,
              ),
            ],
          ),
        ],
      );

      // Seed a previous runtime so failure must keep it intact.
      await store.saveNpuLibrary(
        fileName: 'libLiteRtDispatch_Previous.so',
        openRead: () => Stream<List<int>>.value(valid),
      );

      Future<String> writeArchive(
        List<String> names,
        List<List<int>> payloads,
      ) async {
        final archive = Archive();
        for (var i = 0; i < names.length; i++) {
          archive.addFile(ArchiveFile.bytes(names[i], payloads[i]));
        }
        final path =
            '${root.path}${Platform.pathSeparator}bad-${names.hashCode}.aar';
        await File(path).writeAsBytes(ZipEncoder().encodeBytes(archive));
        return path;
      }

      // Missing entry.
      final missing = await writeArchive(['jni/arm64-v8a/other.so'], [valid]);
      await expectLater(
        store.extractNpuRuntime(spec, [missing], spec.archives.single.entries),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('不完整'),
          ),
        ),
      );

      // Wrong size.
      final wrongSize = await writeArchive(
        ['jni/arm64-v8a/libLiteRtDispatch_Test.so'],
        [
          [...valid, 99],
        ],
      );
      await expectLater(
        store.extractNpuRuntime(spec, [
          wrongSize,
        ], spec.archives.single.entries),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('校验失败'),
          ),
        ),
      );

      // Invalid ELF header (x86_64).
      final badElf = [...valid]..[18] = 62;
      final invalid = await writeArchive(
        ['jni/arm64-v8a/libLiteRtDispatch_Test.so'],
        [badElf],
      );
      await expectLater(
        store.extractNpuRuntime(spec, [invalid], spec.archives.single.entries),
        throwsA(
          isA<LocalModelException>().having(
            (e) => e.message,
            'message',
            contains('AArch64'),
          ),
        ),
      );

      final previous = await store.locateNpuDispatch();
      expect(previous?.fileNames, ['libLiteRtDispatch_Previous.so']);
    },
  );
}
