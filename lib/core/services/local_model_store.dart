import 'dart:io';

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
}

class LlamadartModelStore implements LocalModelStore {
  LlamadartModelStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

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
