import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Fraction of transformer layers kept on the GPU in balanced mode. Leaving
/// the last quarter on the CPU reserves GPU headroom for Flutter's UI thread.
const int balancedGpuLayerNumerator = 3;
const int balancedGpuLayerDenominator = 4;

/// Computes how many layers to offload to the GPU in balanced mode.
///
/// Returns null when [blockCount] is unknown or too small to split, in which
/// case callers keep llama.cpp's default (all layers on the GPU).
int? balancedGpuLayers(int? blockCount) {
  if (blockCount == null || blockCount < 2) return null;
  final target =
      (blockCount * balancedGpuLayerNumerator) ~/ balancedGpuLayerDenominator;
  return target.clamp(1, blockCount - 1).toInt();
}

/// Whether [bytes] starts with the ASCII `GGUF` magic (`0x47 0x47 0x55 0x46`).
bool isGgufMagic(List<int> bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x47 &&
    bytes[1] == 0x47 &&
    bytes[2] == 0x55 &&
    bytes[3] == 0x46;

/// Reads the transformer `block_count` from a GGUF header without loading the
/// model. Returns null when the file is missing, truncated or not GGUF.
Future<int?> readGgufBlockCount(String path) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    final reader = _GgufReader(file);
    final magic = await reader.readBytes(4);
    if (magic == null || !isGgufMagic(magic)) {
      return null;
    }
    final version = await reader.readUint32();
    if (version == null || version < 1 || version > 3) return null;
    final tensorCount = await reader.readUint64();
    final kvCount = await reader.readUint64();
    if (tensorCount == null ||
        kvCount == null ||
        kvCount < 0 ||
        kvCount > 100000) {
      return null;
    }
    for (var i = 0; i < kvCount; i++) {
      final key = await reader.readString();
      if (key == null) return null;
      final type = await reader.readUint32();
      if (type == null) return null;
      final isBlockCount = key == 'block_count' || key.endsWith('.block_count');
      if (isBlockCount && _isIntegerType(type)) {
        final value = await reader.readInteger(type);
        if (value == null || value <= 0 || value > 1000) return null;
        return value;
      }
      if (!await reader.skipValue(type)) return null;
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    if (file != null) {
      try {
        await file.close();
      } catch (_) {
        // Closing a probe handle is best-effort.
      }
    }
  }
}

bool _isIntegerType(int type) =>
    type == 0 ||
    type == 1 ||
    type == 2 ||
    type == 3 ||
    type == 4 ||
    type == 5 ||
    type == 10 ||
    type == 11;

class _GgufReader {
  _GgufReader(this._file);

  static const int _bufferSize = 64 * 1024;
  static const int _maxStringBytes = 1024 * 1024;
  static const int _maxArrayElements = 1000000;
  static const int _maxDepth = 8;

  final RandomAccessFile _file;
  final Uint8List _buffer = Uint8List(_bufferSize);
  int _pos = 0;
  int _len = 0;

  Future<bool> _ensure(int bytes) async {
    if (bytes > _bufferSize) return false;
    if (_len - _pos >= bytes) return true;
    final remaining = _len - _pos;
    if (remaining > 0) {
      _buffer.setRange(0, remaining, _buffer, _pos);
    }
    _pos = 0;
    _len = remaining;
    while (_len < bytes) {
      final read = await _file.readInto(_buffer, _len, _buffer.length - _len);
      if (read <= 0) return false;
      _len += read;
    }
    return true;
  }

  Future<Uint8List?> readBytes(int count) async {
    if (count < 0 || count > _bufferSize) return null;
    if (!await _ensure(count)) return null;
    final result = Uint8List.fromList(_buffer.sublist(_pos, _pos + count));
    _pos += count;
    return result;
  }

  Future<int?> readUint32() async {
    if (!await _ensure(4)) return null;
    final value = ByteData.sublistView(
      _buffer,
      _pos,
      _pos + 4,
    ).getUint32(0, Endian.little);
    _pos += 4;
    return value;
  }

  Future<int?> readInt32() async {
    if (!await _ensure(4)) return null;
    final value = ByteData.sublistView(
      _buffer,
      _pos,
      _pos + 4,
    ).getInt32(0, Endian.little);
    _pos += 4;
    return value;
  }

  Future<int?> readUint64() async {
    if (!await _ensure(8)) return null;
    final value = ByteData.sublistView(
      _buffer,
      _pos,
      _pos + 8,
    ).getUint64(0, Endian.little);
    _pos += 8;
    return value;
  }

  Future<int?> readInt64() async {
    if (!await _ensure(8)) return null;
    final value = ByteData.sublistView(
      _buffer,
      _pos,
      _pos + 8,
    ).getInt64(0, Endian.little);
    _pos += 8;
    return value;
  }

  Future<int?> readInteger(int type) async {
    switch (type) {
      case 0:
        final bytes = await readBytes(1);
        return bytes?.single;
      case 1:
        final bytes = await readBytes(1);
        return bytes?.single.toSigned(8);
      case 2:
        final bytes = await readBytes(2);
        return bytes == null
            ? null
            : ByteData.sublistView(bytes).getUint16(0, Endian.little);
      case 3:
        final bytes = await readBytes(2);
        return bytes == null
            ? null
            : ByteData.sublistView(bytes).getInt16(0, Endian.little);
      case 4:
        return readUint32();
      case 5:
        return readInt32();
      case 10:
        return readUint64();
      case 11:
        return readInt64();
      default:
        return null;
    }
  }

  Future<String?> readString() async {
    final length = await readUint64();
    if (length == null || length < 0 || length > _maxStringBytes) {
      return null;
    }
    final bytes = await readBytes(length);
    if (bytes == null) return null;
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<bool> skip(int bytes) async {
    if (bytes < 0) return false;
    final buffered = _len - _pos;
    if (bytes <= buffered) {
      _pos += bytes;
      return true;
    }
    final remaining = bytes - buffered;
    _pos = 0;
    _len = 0;
    final end = await _file.position();
    await _file.setPosition(end + remaining);
    return true;
  }

  Future<bool> skipValue(int type, {int depth = 0}) async {
    if (depth > _maxDepth) return false;
    final fixed = _fixedSize(type);
    if (fixed != null) return skip(fixed);
    if (type == 8) {
      final length = await readUint64();
      if (length == null || length < 0 || length > _maxStringBytes) {
        return false;
      }
      return skip(length);
    }
    if (type == 9) {
      final elementType = await readUint32();
      final count = await readUint64();
      if (elementType == null ||
          count == null ||
          count < 0 ||
          count > _maxArrayElements) {
        return false;
      }
      final elementSize = _fixedSize(elementType);
      if (elementSize != null) {
        final total = elementSize * count;
        if (total > 1 << 31) return false;
        return skip(total);
      }
      for (var i = 0; i < count; i++) {
        if (!await skipValue(elementType, depth: depth + 1)) return false;
      }
      return true;
    }
    return false;
  }

  static int? _fixedSize(int type) => switch (type) {
    0 || 1 || 7 => 1,
    2 || 3 => 2,
    4 || 5 || 6 => 4,
    10 || 11 || 12 => 8,
    _ => null,
  };
}
