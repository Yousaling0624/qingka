import 'dart:convert';

import 'package:dio/dio.dart';

import 'webdav_config.dart';

class WebDavException implements Exception {
  WebDavException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Thrown when an upload was rejected because the remote file changed since it
/// was downloaded (`If-Match` failed with HTTP 412).
class WebDavConflictException extends WebDavException {
  WebDavConflictException() : super('远程同步文件已被其他设备更新');
}

class WebDavRemoteFile {
  const WebDavRemoteFile({required this.content, this.etag});

  final String content;
  final String? etag;
}

/// Minimal WebDAV client for a single sync file inside a remote collection.
///
/// Only the handful of verbs the sync needs are implemented: `MKCOL`, `GET`,
/// `PUT`, `DELETE` and `PROPFIND` (for connection checks). Basic auth is used
/// over the configured base URL; HTTPS is recommended in the UI.
class WebDavClient {
  WebDavClient({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
              sendTimeout: const Duration(seconds: 30),
              validateStatus: (_) => true,
              followRedirects: true,
              maxRedirects: 5,
            ),
          );

  final Dio _dio;

  static const _probeFileName = 'qingka-connection-test.txt';

  Uri fileUri(WebDavConfig config) =>
      _resolve(config, [WebDavConfig.syncFileName]);

  Uri directoryUri(WebDavConfig config) =>
      _resolve(config, const [], directory: true);

  Uri _resolve(
    WebDavConfig config,
    List<String> extraSegments, {
    bool directory = false,
  }) {
    final base = Uri.parse(config.normalizedBaseUrl);
    final segments = <String>[
      ...base.pathSegments.where((segment) => segment.isNotEmpty),
      ...config.normalizedRemotePath
          .split('/')
          .where((segment) => segment.isNotEmpty),
      ...extraSegments,
    ];
    final encoded = segments.map(Uri.encodeComponent).join('/');
    final path = encoded.isEmpty ? '/' : '/$encoded${directory ? '/' : ''}';
    return base.replace(path: path, query: null, fragment: null);
  }

  Map<String, String> _authHeaders(WebDavConfig config) {
    if (config.username.isEmpty && config.password.isEmpty) {
      return const {};
    }
    final token = base64Encode(
      utf8.encode('${config.username}:${config.password}'),
    );
    return {'Authorization': 'Basic $token'};
  }

  String? _etag(Response<dynamic> response) {
    final etag = response.headers.value('etag');
    if (etag == null || etag.trim().isEmpty) return null;
    return etag.trim();
  }

  Future<Response<T>> _guard<T>(
    String action,
    Future<Response<T>> Function() call,
  ) async {
    try {
      return await call();
    } on DioException catch (e) {
      throw WebDavException(_describeDioError(action, e));
    }
  }

  String _describeDioError(String action, DioException error) {
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => '$action超时，请检查网络或服务器地址',
      DioExceptionType.connectionError => '$action失败：无法连接服务器',
      DioExceptionType.badCertificate => '$action失败：HTTPS 证书无效',
      DioExceptionType.cancel => '$action已取消',
      _ => '$action失败：${error.message ?? '网络错误'}',
    };
  }

  Never _throwHttp(String action, int? statusCode) {
    final code = statusCode ?? 0;
    final message = switch (code) {
      401 || 403 => 'WebDAV 认证失败，请检查用户名和密码',
      404 => '$action失败：远程路径不存在（404）',
      405 => '$action失败：服务器不允许此操作（405）',
      409 => '$action失败：远程目录不存在（409）',
      412 => '远程同步文件已被其他设备更新',
      423 => '$action失败：远程文件被锁定（423）',
      507 => '$action失败：WebDAV 服务器空间不足（507）',
      _ => '$action失败（HTTP $code）',
    };
    throw WebDavException(message);
  }

  void _ensureSuccess(Response<dynamic> response, String action) {
    final code = response.statusCode ?? 0;
    if (code >= 200 && code < 300) return;
    _throwHttp(action, code);
  }

  /// Downloads the sync file. Returns null when the file does not exist yet.
  Future<WebDavRemoteFile?> download(WebDavConfig config) async {
    final response = await _guard(
      '读取远程同步文件',
      () => _dio.getUri<String>(
        fileUri(config),
        options: Options(
          responseType: ResponseType.plain,
          headers: _authHeaders(config),
        ),
      ),
    );
    final code = response.statusCode ?? 0;
    if (code == 404) return null;
    _ensureSuccess(response, '读取远程同步文件');
    final body = response.data ?? '';
    if (body.trim().isEmpty) return null;
    return WebDavRemoteFile(content: body, etag: _etag(response));
  }

  /// Creates the configured remote directory (and missing parents). Existing
  /// collections answer `405 Method Not Allowed`, which is treated as success.
  Future<void> ensureDirectory(WebDavConfig config) async {
    final segments = config.normalizedRemotePath
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isEmpty) return;

    final base = Uri.parse(config.normalizedBaseUrl);
    final accumulated = <String>[
      ...base.pathSegments.where((segment) => segment.isNotEmpty),
    ];
    for (final segment in segments) {
      accumulated.add(segment);
      final uri = base.replace(
        path: '/${accumulated.map(Uri.encodeComponent).join('/')}/',
        query: null,
        fragment: null,
      );
      final response = await _guard(
        '创建远程目录',
        () => _dio.requestUri<String>(
          uri,
          data: '',
          options: Options(
            method: 'MKCOL',
            responseType: ResponseType.plain,
            headers: _authHeaders(config),
          ),
        ),
      );
      final code = response.statusCode ?? 0;
      if (code >= 200 && code < 300) continue;
      if (code == 405) continue;
      if (code == 401 || code == 403) {
        throw WebDavException('WebDAV 认证失败，请检查用户名和密码');
      }
      _throwHttp('创建远程目录', code);
    }
  }

  /// Uploads the sync file, optionally guarded by [etag] with `If-Match`.
  /// Throws [WebDavConflictException] when the server reports a precondition
  /// failure so the caller can re-download and merge again.
  Future<String?> upload(
    WebDavConfig config,
    String content, {
    String? etag,
  }) async {
    await ensureDirectory(config);
    final headers = <String, String>{
      ..._authHeaders(config),
      Headers.contentTypeHeader: 'application/json; charset=utf-8',
    };
    if (etag != null && etag.isNotEmpty) headers['If-Match'] = etag;

    final response = await _guard(
      '上传同步文件',
      () => _dio.putUri<String>(
        fileUri(config),
        data: content,
        options: Options(
          responseType: ResponseType.plain,
          headers: headers,
          contentType: Headers.jsonContentType,
        ),
      ),
    );
    if (response.statusCode == 412) throw WebDavConflictException();
    _ensureSuccess(response, '上传同步文件');
    return _etag(response);
  }

  /// Checks authentication, directory creation and write permission by
  /// writing and removing a tiny probe file.
  Future<void> testConnection(WebDavConfig config) async {
    if (config.normalizedRemotePath.isEmpty) {
      final response = await _guard(
        '连接 WebDAV 服务器',
        () => _dio.requestUri<String>(
          directoryUri(config),
          data: '',
          options: Options(
            method: 'PROPFIND',
            responseType: ResponseType.plain,
            headers: {..._authHeaders(config), 'Depth': '0'},
          ),
        ),
      );
      _ensureSuccess(response, '连接 WebDAV 服务器');
    } else {
      await ensureDirectory(config);
    }

    final probeUri = _resolve(config, [_probeFileName]);
    final put = await _guard(
      '写入测试文件',
      () => _dio.putUri<String>(
        probeUri,
        data: 'ok',
        options: Options(
          responseType: ResponseType.plain,
          headers: _authHeaders(config),
        ),
      ),
    );
    _ensureSuccess(put, '写入测试文件');
    try {
      await _guard(
        '清理测试文件',
        () => _dio.deleteUri<String>(
          probeUri,
          options: Options(
            responseType: ResponseType.plain,
            headers: _authHeaders(config),
          ),
        ),
      );
    } catch (_) {
      // A leftover probe file is harmless; write access is already proven.
    }
  }
}
