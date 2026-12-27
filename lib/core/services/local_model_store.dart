import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';

import '../models/local_model.dart';
import 'local_model_runtime.dart';

/// Paths of a fully downloaded model tier.
class LocalModelPaths {
  const LocalModelPaths({required this.modelPath, this.projectorPath});

  final String modelPath;
  final String? projectorPath;
}

typedef LocalModelDownloadProgress = void Function(
  int receivedBytes,
  int totalBytes,
);

class LocalModelDownloadCancelled implements Exception {
  const LocalModelDownloadCancelled();
}

/// Stores downloaded model files in app-private storage.
///
/// The production implementation wraps llamadart's resumable, SHA-256
/// verifying download manager. A test fake can implement this interface
/// without touching the network or disk.
abstract class LocalModelStore {
  Future<LocalModelPaths?> locate(LocalModelSpec spec);

  Future<LocalModelPaths> download(
    LocalModelSpec spec, {
    required LocalModelDownloadProgress onProgress,
    required ModelDownloadCancelToken cancelToken,
    LocalModelDownloadSource source = LocalModelDownloadSource.domestic,
  });

  Future<void> remove(LocalModelSpec spec);

  /// Locates the imported custom GGUF LoRA adapter, if any.
  Future<LocalLoraAdapter?> locateLora();

  /// Downloads [preset]'s GGUF LoRA adapter, verifies its SHA-256 and stores
  /// it in the LoRA slot, replacing any previous adapter.
  Future<LocalLoraAdapter> downloadLora(
    LocalLoraPreset preset, {
    required LocalModelDownloadProgress onProgress,
    required ModelDownloadCancelToken cancelToken,
    LocalModelDownloadSource source = LocalModelDownloadSource.domestic,
  });

  /// Copies a picked GGUF LoRA adapter into app-private storage, replacing any
  /// previous adapter only after the new file passed validation.
  Future<LocalLoraAdapter> saveLora({
    required String fileName,
    required Stream<List<int>> Function() openRead,
    int? expectedBytes,
    String? presetId,
  });

  /// Deletes the imported LoRA adapter and its metadata from app storage.
  Future<void> removeLora();

  /// Locates imported vendor NPU runtime libraries, if any.
  Future<LocalNpuDispatch?> locateNpuDispatch();

  /// Copies a picked vendor NPU runtime library into app-private storage.
  ///
  /// Importing a dispatcher (`libLiteRt*Dispatch*.so`) replaces any previous
  /// dispatcher so LiteRT-LM sees exactly one vendor runtime.
  Future<LocalNpuDispatch> saveNpuLibrary({
    required String fileName,
    required Stream<List<int>> Function() openRead,
    int? expectedBytes,
  });

  /// Deletes every imported NPU runtime library from app storage.
  Future<void> removeNpuDispatch();

  /// Downloads the official NPU runtime archives for [spec], extracts the
  /// libraries needed for [hexagonVersion] (all when null) into the NPU
  /// dispatch directory and replaces any previously installed libraries.
  Future<LocalNpuDispatch> downloadNpuRuntime(
    LocalNpuRuntimeSpec spec, {
    String? hexagonVersion,
    required LocalModelDownloadProgress onProgress,
    required ModelDownloadCancelToken cancelToken,
    LocalModelDownloadSource source = LocalModelDownloadSource.domestic,
  });
}

class LlamadartModelStore implements LocalModelStore {
  LlamadartModelStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  static const _loraDirName = 'lora';
  static const _loraFileName = 'lora_adapter.gguf';
  static const _loraMetaName = 'lora_adapter.json';
  static const _npuDirName = 'npu';

  final Future<Directory> Function() _directoryProvider;
  Future<DefaultModelDownloadManager>? _managerFuture;

  Future<DefaultModelDownloadManager> _manager() async {
    final existing = _managerFuture;
    if (existing != null) return existing;
    final future = _createManager();
    _managerFuture = future;
    try {
      return await future;
    } catch (_) {
      if (identical(_managerFuture, future)) _managerFuture = null;
      rethrow;
    }
  }

  Future<DefaultModelDownloadManager> _createManager() async {
    final support = await _directoryProvider();
    final directory = Directory(
      '${support.path}${Platform.pathSeparator}local_models',
    );
    await directory.create(recursive: true);
    return DefaultModelDownloadManager.appPrivate(
      cacheDirectory: directory.path,
    );
  }

  static List<Uri> _urisFor(
    LocalModelFileSpec file,
    LocalModelDownloadSource source,
  ) => file.downloadUris(source);

  static ModelSource _sourceFor(LocalModelFileSpec file, Uri uri) =>
      ModelSource.url(uri);

  Future<ModelCacheEntry?> _findEntry(
    DefaultModelDownloadManager manager,
    LocalModelFileSpec file,
  ) async {
    for (final uri in file.allDownloadUris) {
      try {
        final entry = await manager.get(_sourceFor(file, uri).cacheKey);
        if (entry == null) continue;
        final digest = entry.sha256?.toLowerCase();
        if (digest != null && digest != file.sha256.toLowerCase()) continue;
        final stored = File(entry.filePath);
        if (!await stored.exists()) continue;
        if (await stored.length() != file.sizeBytes) continue;
        return entry;
      } catch (_) {
        // A corrupt or unreadable cache entry is treated as missing.
      }
    }
    return null;
  }

  @override
  Future<LocalModelPaths?> locate(LocalModelSpec spec) async {
    final manager = await _manager();
    final model = await _findEntry(manager, spec.modelFile);
    if (model == null) return null;
    final projectorFile = spec.projectorFile;
    String? projectorPath;
    if (projectorFile != null) {
      final projector = await _findEntry(manager, projectorFile);
      if (projector == null) return null;
      projectorPath = projector.filePath;
    }
    return LocalModelPaths(
      modelPath: model.filePath,
      projectorPath: projectorPath,
    );
  }

  @override
  Future<LocalModelPaths> download(
    LocalModelSpec spec, {
    required LocalModelDownloadProgress onProgress,
    required ModelDownloadCancelToken cancelToken,
    LocalModelDownloadSource source = LocalModelDownloadSource.domestic,
  }) async {
    final manager = await _manager();
    final total = spec.totalBytes;
    var completed = 0;
    final paths = <String>[];

    for (final file in spec.files) {
      if (cancelToken.isCancelled) {
        throw const LocalModelDownloadCancelled();
      }
      onProgress(completed, total);

      ModelCacheEntry? entry;
      Object? lastError;
      for (final uri in _urisFor(file, source)) {
        if (cancelToken.isCancelled) {
          throw const LocalModelDownloadCancelled();
        }
        try {
          entry = await manager.ensureModel(
            _sourceFor(file, uri),
            options: ModelLoadOptions(
              sha256: file.sha256,
              cancelToken: cancelToken,
              // Try the primary endpoint, then the mirror, without a long
              // retry tail on networks where one endpoint is unreachable.
              maxRetries: 1,
            ),
            onProgress: (progress) {
              final received = completed + progress.receivedBytes;
              onProgress(received > total ? total : received, total);
            },
          );
          break;
        } catch (error) {
          lastError = error;
          if (cancelToken.isCancelled) {
            throw const LocalModelDownloadCancelled();
          }
        }
      }

      if (entry == null) {
        throw LocalModelException(_describeDownloadError(lastError));
      }
      if (cancelToken.isCancelled) {
        throw const LocalModelDownloadCancelled();
      }
      paths.add(entry.filePath);
      completed += file.sizeBytes;
      onProgress(completed, total);
    }

    return LocalModelPaths(
      modelPath: paths.first,
      projectorPath: paths.length > 1 ? paths[1] : null,
    );
  }

  @override
  Future<void> remove(LocalModelSpec spec) async {
    final manager = await _manager();
    Object? lastError;
    for (final file in spec.files) {
      for (final uri in file.allDownloadUris) {
        try {
          await manager.remove(_sourceFor(file, uri).cacheKey);
        } catch (error) {
          lastError = error;
        }
      }
    }
    if (lastError != null) {
      throw LocalModelException('删除本地模型失败，请稍后重试');
    }
  }

  Future<Directory> _loraDirectory() async {
    final support = await _directoryProvider();
    final directory = Directory(
      '${support.path}${Platform.pathSeparator}local_models'
      '${Platform.pathSeparator}$_loraDirName',
    );
    await directory.create(recursive: true);
    return directory;
  }

  @override
  Future<LocalLoraAdapter?> locateLora() async {
    try {
      final directory = await _loraDirectory();
      final path = _loraPath(directory, _loraFileName);
      final file = File(path);
      if (!await file.exists()) return null;
      final size = await file.length();
      var fileName = _loraFileName;
      String? presetId;
      try {
        final meta = File(_loraPath(directory, _loraMetaName));
        if (await meta.exists()) {
          final decoded = jsonDecode(await meta.readAsString());
          if (decoded is Map) {
            if (decoded['fileName'] is String) {
              final name = (decoded['fileName'] as String).trim();
              if (name.isNotEmpty) fileName = name;
            }
            if (decoded['presetId'] is String) {
              final id = (decoded['presetId'] as String).trim();
              if (id.isNotEmpty) presetId = id;
            }
          }
        }
      } catch (_) {
        // Metadata only supplies the display name and preset id; fall back to
        // the fixed name and a plain imported adapter.
      }
      return LocalLoraAdapter(
        fileName: fileName,
        path: path,
        sizeBytes: size,
        presetId: presetId,
      );
    } catch (_) {
      // A missing directory or unreadable metadata is treated as "no adapter".
      return null;
    }
  }

  @override
  Future<LocalLoraAdapter> downloadLora(
    LocalLoraPreset preset, {
    required LocalModelDownloadProgress onProgress,
    required ModelDownloadCancelToken cancelToken,
    LocalModelDownloadSource source = LocalModelDownloadSource.domestic,
  }) async {
    final manager = await _manager();
    final file = preset.file;
    final total = file.sizeBytes;
    onProgress(0, total);

    ModelCacheEntry? entry;
    Object? lastError;
    for (final uri in _urisFor(file, source)) {
      if (cancelToken.isCancelled) {
        throw const LocalModelDownloadCancelled();
      }
      try {
        entry = await manager.ensureModel(
          _sourceFor(file, uri),
          options: ModelLoadOptions(
            sha256: file.sha256,
            cancelToken: cancelToken,
            maxRetries: 1,
          ),
          onProgress: (progress) {
            final received = progress.receivedBytes;
            onProgress(received > total ? total : received, total);
          },
        );
        break;
      } catch (error) {
        lastError = error;
        if (cancelToken.isCancelled) {
          throw const LocalModelDownloadCancelled();
        }
      }
    }

    if (entry == null) {
      throw LocalModelException(_describeDownloadError(lastError));
    }
    if (cancelToken.isCancelled) {
      throw const LocalModelDownloadCancelled();
    }
    onProgress(total, total);
    try {
      return await saveLora(
        fileName: file.fileName,
        presetId: preset.id,
        expectedBytes: total,
        openRead: () => File(entry!.filePath).openRead(),
      );
    } finally {
      // The verified download sits in the cache; drop it once copied into the
      // LoRA slot so the adapter is not stored twice.
      for (final uri in file.allDownloadUris) {
        try {
          await manager.remove(_sourceFor(file, uri).cacheKey);
        } catch (_) {
          // Best-effort cleanup of the download cache.
        }
      }
    }
  }

  @override
  Future<LocalLoraAdapter> saveLora({
    required String fileName,
    required Stream<List<int>> Function() openRead,
    int? expectedBytes,
    String? presetId,
  }) async {
    const maxBytes = LocalModelCatalog.loraMaxBytes;
    if (expectedBytes != null && expectedBytes > maxBytes) {
      throw LocalModelException(_loraTooLargeMessage);
    }
    if (expectedBytes == 0) {
      throw LocalModelException(_loraEmptyMessage);
    }

    File? temp;
    IOSink? sink;
    try {
      final directory = await _loraDirectory();
      final target = File(_loraPath(directory, _loraFileName));
      temp = File(_loraPath(directory, '$_loraFileName.tmp'));
      final meta = File(_loraPath(directory, _loraMetaName));
      if (await temp.exists()) await temp.delete();
      sink = temp.openWrite();
      var total = 0;
      final magic = <int>[];
      await for (final chunk in openRead()) {
        if (chunk.isEmpty) continue;
        if (magic.length < 4) {
          for (final byte in chunk) {
            if (magic.length >= 4) break;
            magic.add(byte);
          }
        }
        total += chunk.length;
        if (total > maxBytes) {
          throw LocalModelException(_loraTooLargeMessage);
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (total == 0) {
        throw LocalModelException(_loraEmptyMessage);
      }
      if (magic.length < 4 ||
          magic[0] != 0x47 ||
          magic[1] != 0x55 ||
          magic[2] != 0x47 ||
          magic[3] != 0x46) {
        throw LocalModelException(_loraInvalidMessage);
      }
      if (await target.exists()) await target.delete();
      await temp.rename(target.path);
      temp = null;
      try {
        await meta.writeAsString(
          jsonEncode({
            'fileName': fileName,
            'sizeBytes': total,
            'presetId': ?presetId,
          }),
        );
      } catch (_) {
        // Keep the adapter even if the display name cannot be cached.
      }
      return LocalLoraAdapter(
        fileName: fileName,
        path: target.path,
        sizeBytes: total,
        presetId: presetId,
      );
    } on LocalModelException {
      await _cleanupTemp(sink, temp);
      rethrow;
    } catch (error) {
      await _cleanupTemp(sink, temp);
      final raw = error.toString().toLowerCase();
      if (raw.contains('no space') ||
          raw.contains('space left') ||
          raw.contains('enospc') ||
          raw.contains('space')) {
        throw LocalModelException('手机存储空间不足，无法保存 LoRA 适配器');
      }
      throw LocalModelException('保存 LoRA 适配器失败，请检查文件是否可读后重试');
    }
  }

  @override
  Future<void> removeLora() async {
    try {
      final directory = await _loraDirectory();
      for (final name in [_loraFileName, '$_loraFileName.tmp', _loraMetaName]) {
        final file = File(_loraPath(directory, name));
        if (await file.exists()) await file.delete();
      }
    } catch (_) {
      throw LocalModelException('删除 LoRA 适配器失败，请稍后重试');
    }
  }

  static const _loraTooLargeMessage = 'LoRA 适配器过大（最大 1 GB），请换用更小的适配器';
  static const _loraEmptyMessage = 'LoRA 适配器文件为空';
  static const _loraInvalidMessage =
      '文件不是有效的 GGUF 文件，请选择 llama.cpp 格式的 GGUF LoRA 适配器';

  static String _loraPath(Directory directory, String name) =>
      '${directory.path}${Platform.pathSeparator}$name';

  Future<Directory> _npuDirectory() async {
    final support = await _directoryProvider();
    final directory = Directory(
      '${support.path}${Platform.pathSeparator}local_models'
      '${Platform.pathSeparator}$_npuDirName',
    );
    await directory.create(recursive: true);
    return directory;
  }

  @override
  Future<LocalNpuDispatch?> locateNpuDispatch() async {
    try {
      final directory = await _npuDirectory();
      final files = <File>[];
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        final name = _baseName(entity.path);
        if (name.endsWith('.so')) files.add(entity);
      }
      if (files.isEmpty) return null;
      files.sort((a, b) => _baseName(a.path).compareTo(_baseName(b.path)));
      var total = 0;
      final names = <String>[];
      for (final file in files) {
        names.add(_baseName(file.path));
        total += await file.length();
      }
      return LocalNpuDispatch(
        directoryPath: directory.path,
        fileNames: names,
        sizeBytes: total,
      );
    } catch (_) {
      // A missing directory or unreadable file is treated as "not imported".
      return null;
    }
  }

  @override
  Future<LocalNpuDispatch> saveNpuLibrary({
    required String fileName,
    required Stream<List<int>> Function() openRead,
    int? expectedBytes,
  }) async {
    const maxBytes = LocalModelCatalog.npuLibraryMaxBytes;
    if (expectedBytes != null && expectedBytes > maxBytes) {
      throw LocalModelException(_npuTooLargeMessage);
    }
    if (expectedBytes == 0) {
      throw LocalModelException(_npuEmptyMessage);
    }
    final name = _baseName(fileName);
    if (!name.endsWith('.so') || name.startsWith('.')) {
      throw LocalModelException(_npuInvalidNameMessage);
    }

    File? temp;
    IOSink? sink;
    try {
      final directory = await _npuDirectory();
      final target = File(_loraPath(directory, name));
      temp = File(_loraPath(directory, '$name.tmp'));
      if (await temp.exists()) await temp.delete();
      sink = temp.openWrite();
      var total = 0;
      final header = <int>[];
      await for (final chunk in openRead()) {
        if (chunk.isEmpty) continue;
        if (header.length < _elfHeaderBytes) {
          for (final byte in chunk) {
            header.add(byte);
            if (header.length >= _elfHeaderBytes) break;
          }
        }
        total += chunk.length;
        if (total > maxBytes) {
          throw LocalModelException(_npuTooLargeMessage);
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (total == 0) {
        throw LocalModelException(_npuEmptyMessage);
      }
      final invalid = _validateNpuElfHeader(header);
      if (invalid != null) throw LocalModelException(invalid);
      if (await target.exists()) await target.delete();
      await temp.rename(target.path);
      temp = null;
      if (isNpuDispatcherFileName(name)) {
        // LiteRT refuses a directory with more than one vendor dispatcher.
        await for (final entity in directory.list()) {
          if (entity is! File) continue;
          final existing = _baseName(entity.path);
          if (existing == name) continue;
          if (isNpuDispatcherFileName(existing) ||
              existing.endsWith('.so.tmp')) {
            try {
              await entity.delete();
            } catch (_) {
              // A leftover dispatcher is reported by the NPU probe.
            }
          }
        }
      }
      final located = await locateNpuDispatch();
      if (located == null) {
        throw LocalModelException(_npuSaveFailedMessage);
      }
      return located;
    } on LocalModelException {
      await _cleanupTemp(sink, temp);
      rethrow;
    } catch (error) {
      await _cleanupTemp(sink, temp);
      final raw = error.toString().toLowerCase();
      if (raw.contains('no space') ||
          raw.contains('space left') ||
          raw.contains('enospc') ||
          raw.contains('space')) {
        throw LocalModelException('手机存储空间不足，无法保存 NPU 运行库');
      }
      throw LocalModelException(_npuSaveFailedMessage);
    }
  }

  @override
  Future<void> removeNpuDispatch() async {
    try {
      final directory = await _npuDirectory();
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        try {
          await entity.delete();
        } catch (_) {
          // Keep deleting the remaining libraries.
        }
      }
    } catch (_) {
      throw LocalModelException('删除 NPU 运行库失败，请稍后重试');
    }
  }

  @override
  Future<LocalNpuDispatch> downloadNpuRuntime(
    LocalNpuRuntimeSpec spec, {
    String? hexagonVersion,
    required LocalModelDownloadProgress onProgress,
    required ModelDownloadCancelToken cancelToken,
    LocalModelDownloadSource source = LocalModelDownloadSource.domestic,
  }) async {
    final selected = spec.entriesForHexagon(hexagonVersion);
    if (selected.isEmpty) {
      throw LocalModelException('当前设备没有可用的 NPU 运行库文件');
    }
    final manager = await _manager();
    final total = spec.totalDownloadBytes;
    var completed = 0;
    onProgress(0, total);
    final archivePaths = <String>[];
    try {
      for (final archive in spec.archives) {
        if (cancelToken.isCancelled) {
          throw const LocalModelDownloadCancelled();
        }
        ModelCacheEntry? entry;
        Object? lastError;
        for (final uri in _urisFor(archive.file, source)) {
          if (cancelToken.isCancelled) {
            throw const LocalModelDownloadCancelled();
          }
          try {
            entry = await manager.ensureModel(
              _sourceFor(archive.file, uri),
              options: ModelLoadOptions(
                sha256: archive.file.sha256,
                cancelToken: cancelToken,
                maxRetries: 1,
              ),
              onProgress: (progress) {
                final received = completed + progress.receivedBytes;
                onProgress(received > total ? total : received, total);
              },
            );
            break;
          } catch (error) {
            lastError = error;
            if (cancelToken.isCancelled) {
              throw const LocalModelDownloadCancelled();
            }
          }
        }
        if (entry == null) {
          throw LocalModelException(_describeDownloadError(lastError));
        }
        if (cancelToken.isCancelled) {
          throw const LocalModelDownloadCancelled();
        }
        archivePaths.add(entry.filePath);
        completed += archive.file.sizeBytes;
        onProgress(completed, total);
      }
      final dispatch = await extractNpuRuntime(spec, archivePaths, selected);
      onProgress(total, total);
      return dispatch;
    } finally {
      for (final archive in spec.archives) {
        for (final uri in archive.file.allDownloadUris) {
          try {
            await manager.remove(_sourceFor(archive.file, uri).cacheKey);
          } catch (_) {
            // Best-effort cleanup of the downloaded runtime archive.
          }
        }
      }
    }
  }

  /// Extracts the selected libraries from downloaded NPU runtime archives,
  /// validates their size and AArch64 ELF header, then replaces the previous
  /// NPU dispatch directory. Exposed for tests so extraction can be verified
  /// without network access.
  Future<LocalNpuDispatch> extractNpuRuntime(
    LocalNpuRuntimeSpec spec,
    List<String> archivePaths,
    List<LocalNpuLibraryEntry> selected,
  ) async {
    final selectedEntries = selected.toSet();
    final extracted = <String, List<int>>{};
    for (var index = 0; index < spec.archives.length; index++) {
      final archive = spec.archives[index];
      final wanted = [
        for (final entry in archive.entries)
          if (selectedEntries.contains(entry)) entry,
      ];
      if (wanted.isEmpty) continue;
      InputFileStream? stream;
      final openedFiles = <ArchiveFile>[];
      try {
        stream = InputFileStream(archivePaths[index]);
        final decoded = ZipDecoder().decodeStream(stream);
        final byPath = <String, ArchiveFile>{
          for (final file in decoded.files)
            file.name.replaceAll('\\', '/'): file,
        };
        final byBaseName = <String, ArchiveFile>{
          for (final file in decoded.files) _baseName(file.name): file,
        };
        for (final entry in wanted) {
          final archiveFile =
              byPath[entry.archivePath] ??
              byBaseName[_baseName(entry.archivePath)];
          if (archiveFile == null) {
            throw LocalModelException('NPU 运行库文件不完整，请重试下载');
          }
          openedFiles.add(archiveFile);
          final bytes = archiveFile.readBytes();
          if (bytes == null || bytes.isEmpty) {
            throw LocalModelException('NPU 运行库文件为空');
          }
          if (bytes.length != entry.sizeBytes) {
            throw LocalModelException('NPU 运行库文件校验失败，请重试下载');
          }
          final headerLength = bytes.length < _elfHeaderBytes
              ? bytes.length
              : _elfHeaderBytes;
          final invalid = _validateNpuElfHeader(bytes.sublist(0, headerLength));
          if (invalid != null) throw LocalModelException(invalid);
          extracted[entry.fileName] = bytes;
        }
      } on LocalModelException {
        rethrow;
      } catch (_) {
        throw LocalModelException('解压 NPU 运行库失败，请重试下载');
      } finally {
        for (final file in openedFiles) {
          try {
            await file.close();
          } catch (_) {
            // Closing the decompressed cache is best-effort.
          }
        }
        try {
          await stream?.close();
        } catch (_) {
          // Closing the archive file handle is best-effort.
        }
      }
    }
    if (extracted.length != selected.length) {
      throw LocalModelException('NPU 运行库文件不完整，请重试下载');
    }

    final directory = await _npuDirectory();
    final temps = <String, File>{};
    try {
      for (final item in extracted.entries) {
        final temp = File(_loraPath(directory, '${item.key}.tmp'));
        if (await temp.exists()) await temp.delete();
        await temp.writeAsBytes(item.value, flush: true);
        temps[item.key] = temp;
      }
      // Replace the old runtime only after every library passed validation.
      final tempNames = {for (final key in temps.keys) '$key.tmp'};
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        final name = _baseName(entity.path);
        if (temps.containsKey(name) || tempNames.contains(name)) continue;
        try {
          await entity.delete();
        } catch (_) {
          // Keep replacing the remaining files; the probe reports leftovers.
        }
      }
      for (final item in temps.entries) {
        final target = File(_loraPath(directory, item.key));
        if (await target.exists()) await target.delete();
        await item.value.rename(target.path);
      }
    } on LocalModelException {
      await _cleanupNpuTemps(temps);
      rethrow;
    } catch (error) {
      await _cleanupNpuTemps(temps);
      final raw = error.toString().toLowerCase();
      if (raw.contains('no space') ||
          raw.contains('space left') ||
          raw.contains('enospc') ||
          raw.contains('space')) {
        throw LocalModelException('手机存储空间不足，无法保存 NPU 运行库');
      }
      throw LocalModelException(_npuSaveFailedMessage);
    }
    final located = await locateNpuDispatch();
    if (located == null) throw LocalModelException(_npuSaveFailedMessage);
    return located;
  }

  static Future<void> _cleanupNpuTemps(Map<String, File> temps) async {
    for (final temp in temps.values) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {
        // Best-effort cleanup of temporary NPU library files.
      }
    }
  }

  static String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final slash = normalized.lastIndexOf('/');
    return slash < 0 ? normalized : normalized.substring(slash + 1);
  }

  static const _npuTooLargeMessage = 'NPU 运行库过大（最大 512 MB），请确认选择了正确的文件';
  static const _npuEmptyMessage = 'NPU 运行库文件为空';
  static const _npuInvalidNameMessage =
      '请选择 .so 格式的厂商 NPU 运行库（如 libLiteRtDispatch_Qualcomm.so）';
  static const _npuInvalidMessage = '文件不是有效的 Android 原生库（ELF .so）';
  static const _npuUnsupportedArchMessage =
      'NPU 运行库必须为 64 位小端 AArch64 ELF 文件（Android arm64）';
  static const _npuSaveFailedMessage = '保存 NPU 运行库失败，请检查文件是否可读后重试';
  static const _elfHeaderBytes = 20;

  static String? _validateNpuElfHeader(List<int> header) {
    if (header.length < _elfHeaderBytes ||
        header[0] != 0x7f ||
        header[1] != 0x45 ||
        header[2] != 0x4c ||
        header[3] != 0x46) {
      return _npuInvalidMessage;
    }
    final elfClass = header[4];
    final byteOrder = header[5];
    final objectType = header[16] | (header[17] << 8);
    final machine = header[18] | (header[19] << 8);
    if (elfClass != 2 || byteOrder != 1 || objectType != 3 || machine != 183) {
      return _npuUnsupportedArchMessage;
    }
    return null;
  }

  static Future<void> _cleanupTemp(IOSink? sink, File? temp) async {
    if (sink != null) {
      try {
        await sink.close();
      } catch (_) {
        // Ignore a broken sink; the temporary file is removed below.
      }
    }
    if (temp == null) return;
    try {
      if (await temp.exists()) await temp.delete();
    } catch (_) {
      // Best-effort cleanup of the temporary adapter file.
    }
  }

  static String _describeDownloadError(Object? error) {
    if (error is LocalModelException) return error.message;
    final raw = error is LlamaException
        ? error.message
        : (error?.toString() ?? '');
    final lower = raw.toLowerCase();
    if (lower.contains('sha') || lower.contains('checksum')) {
      return '模型文件校验失败，请重试下载';
    }
    if (lower.contains('space') || lower.contains('no space')) {
      return '手机存储空间不足，无法下载本地模型';
    }
    if (lower.contains('timeout') || lower.contains('timed out')) {
      return '下载超时，请检查网络后重试';
    }
    if (lower.contains('socket') ||
        lower.contains('handshake') ||
        lower.contains('connection') ||
        lower.contains('network')) {
      return '下载失败，请检查网络后重试';
    }
    return '模型下载失败，请稍后重试';
  }
}
