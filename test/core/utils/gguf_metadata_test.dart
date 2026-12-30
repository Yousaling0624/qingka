import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/utils/gguf_metadata.dart';

class _GgufBuilder {
  final BytesBuilder _bytes = BytesBuilder();

  void uint8(int value) => _bytes.addByte(value);
  void uint32(int value) {
    final data = ByteData(4)..setUint32(0, value, Endian.little);
    _bytes.add(data.buffer.asUint8List());
  }

  void uint64(int value) {
    final data = ByteData(8)..setUint64(0, value, Endian.little);
    _bytes.add(data.buffer.asUint8List());
  }

  void string(String value) {
    final encoded = value.codeUnits;
    uint64(encoded.length);
    _bytes.add(encoded);
  }

  void header({required int kvCount}) {
    _bytes.add(const [0x47, 0x47, 0x55, 0x46]);
    uint32(3);
    uint64(0);
    uint64(kvCount);
  }

  void keyString(String key, String value) {
    string(key);
    uint32(8);
    string(value);
  }

  void keyUint32(String key, int value) {
    string(key);
    uint32(4);
    uint32(value);
  }

  void keyStringArray(String key, List<String> values) {
    string(key);
    uint32(9);
    uint32(8);
    uint64(values.length);
    for (final value in values) {
      string(value);
    }
  }

  Uint8List toBytes() => _bytes.toBytes();
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('qingka_gguf_test');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('isGgufMagic accepts only the GGUF magic', () {
    expect(isGgufMagic(const [0x47, 0x47, 0x55, 0x46]), isTrue);
    expect(isGgufMagic(const [0x47, 0x55, 0x47, 0x46]), isFalse);
    expect(isGgufMagic(const [0x47, 0x47, 0x55]), isFalse);
  });

  test('reads block_count after strings and string arrays', () async {
    final builder = _GgufBuilder()
      ..header(kvCount: 4)
      ..keyString('general.architecture', 'qwen35')
      ..keyStringArray('tokenizer.ggml.tokens', ['<unk>', '米饭', '鸡蛋'])
      ..keyUint32('qwen35.embedding_length', 2048)
      ..keyUint32('qwen35.block_count', 32);
    final file = File('${tempDir.path}/model.gguf');
    await file.writeAsBytes(builder.toBytes());

    expect(await readGgufBlockCount(file.path), 32);
  });

  test('returns null for missing, truncated or non-GGUF files', () async {
    expect(await readGgufBlockCount('${tempDir.path}/missing.gguf'), isNull);

    final bad = File('${tempDir.path}/bad.gguf');
    await bad.writeAsBytes(const [1, 2, 3, 4]);
    expect(await readGgufBlockCount(bad.path), isNull);

    final builder = _GgufBuilder()
      ..header(kvCount: 1)
      ..keyUint32('qwen35.block_count', 24);
    final truncated = File('${tempDir.path}/truncated.gguf');
    final bytes = builder.toBytes();
    await truncated.writeAsBytes(bytes.sublist(0, bytes.length - 2));
    expect(await readGgufBlockCount(truncated.path), isNull);
  });

  test('returns null when block_count is absent', () async {
    final builder = _GgufBuilder()
      ..header(kvCount: 1)
      ..keyString('general.architecture', 'qwen35');
    final file = File('${tempDir.path}/no-block.gguf');
    await file.writeAsBytes(builder.toBytes());

    expect(await readGgufBlockCount(file.path), isNull);
  });

  test('balanced GPU layers offloads three quarters of the blocks', () {
    expect(balancedGpuLayers(32), 24);
    expect(balancedGpuLayers(24), 18);
    expect(balancedGpuLayers(2), 1);
    expect(balancedGpuLayers(1), isNull);
    expect(balancedGpuLayers(null), isNull);
  });
}
