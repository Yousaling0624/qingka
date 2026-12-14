import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../db/app_database.dart';
import '../models/models.dart';

class WebDavException implements Exception {
  WebDavException(this.message);
  final String message;

  @override
  String toString() => message;
}

class WebDavConfig {
  const WebDavConfig({this.url = '', this.username = '', this.password = ''});

  final String url;
  final String username;
  final String password;

  bool get isConfigured => normalizeWebDavUrl(url).isNotEmpty;

  WebDavConfig copyWith({String? url, String? username, String? password}) =>
      WebDavConfig(
        url: url ?? this.url,
        username: username ?? this.username,
        password: password ?? this.password,
      );
}

class WebDavFile {
  const WebDavFile({required this.name, this.lastModified, this.size});

  final String name;
  final DateTime? lastModified;
  final int? size;
}

/// Normalizes a WebDAV folder URL: adds https:// when no scheme is given and
/// guarantees a trailing slash so relative file names can be appended.
String normalizeWebDavUrl(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return '';
  if (!value.contains('://')) value = 'https://$value';
  while (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  return '$value/';
}

/// Minimal WebDAV client for JSON backups: PROPFIND, MKCOL, PUT and GET with
/// HTTP Basic auth. Works with Nextcloud, 坚果云, Synology and similar servers.
class WebDavService {
  WebDavService({Dio? dio, FlutterSecureStorage? storage})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 60),
              sendTimeout: const Duration(seconds: 60),
              validateStatus: (_) => true,
            ),
          ),
      _storage = storage ?? const FlutterSecureStorage();

  final Dio _dio;
  final FlutterSecureStorage _storage;

  static const passwordStorageKey = 'webdav.password';
  static const backupPrefix = 'qingka-backup-';
  static const backupSuffix = '.json';
  static const maxBackups = 10;

  Future<WebDavConfig> loadConfig(AppDatabase db) async {
    final url = await db.getSetting(SettingsKeys.webDavUrl) ?? '';
    final username = await db.getSetting(SettingsKeys.webDavUsername) ?? '';
    final password = await _storage.read(key: passwordStorageKey) ?? '';
    return WebDavConfig(url: url, username: username, password: password);
  }

  Future<void> saveConfig(AppDatabase db, WebDavConfig config) async {
    await db.setSettings({
      SettingsKeys.webDavUrl: normalizeWebDavUrl(config.url),
      SettingsKeys.webDavUsername: config.username.trim(),
    });
    final password = config.password;
    if (password.isEmpty) {
      await _storage.delete(key: passwordStorageKey);
    } else {
      await _storage.write(key: passwordStorageKey, value: password);
    }
  }

  Future<void> clearPassword() => _storage.delete(key: passwordStorageKey);

  Map<String, String> _headers(
    WebDavConfig config, {
    Map<String, String> extra = const {},
  }) {
    final headers = <String, String>{...extra};
    if (config.username.isNotEmpty || config.password.isNotEmpty) {
      final token = base64Encode(
        utf8.encode('${config.username}:${config.password}'),
      );
      headers['Authorization'] = 'Basic $token';
    }
    return headers;
  }

  Future<Response<dynamic>> _send(
    String method,
    String url,
    WebDavConfig config, {
    Map<String, String> headers = const {},
    Object? data,
  }) {
    return _dio.request<dynamic>(
      url,
      data: data,
      options: Options(
        method: method,
        headers: _headers(config, extra: headers),
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
      ),
    );
  }

  /// Verifies credentials and the target folder. The folder is created when
  /// the server reports 404.
  Future<String> testConnection(WebDavConfig config) async {
    final base = _requireBase(config);
    final response = await _guard(
      () => _send('PROPFIND', base, config, headers: {'Depth': '0'}),
    );
    final status = response.statusCode ?? 0;
    if (status == 200 || status == 207) return '连接成功';
    if (status == 404) {
      await _ensureDirectory(config, base);
      return '连接成功（已创建备份目录）';
    }
    throw _statusError(status);
  }

  Future<void> _ensureDirectory(WebDavConfig config, String base) async {
    final response = await _guard(() => _send('MKCOL', base, config));
    final status = response.statusCode ?? 0;
    if (status == 200 ||
        status == 201 ||
        status == 204 ||
        status == 405 ||
        status == 301) {
      return;
    }
    throw _statusError(status);
  }

  Future<List<WebDavFile>> listBackups(
    WebDavConfig config, {
    int limit = maxBackups,
  }) async {
    final base = _requireBase(config);
    final response = await _guard(
      () => _send('PROPFIND', base, config, headers: {'Depth': '1'}),
    );
    final status = response.statusCode ?? 0;
    if (status == 404) return const [];
    if (status != 200 && status != 207) throw _statusError(status);
    final body = response.data?.toString() ?? '';
    final files = parsePropfind(body);
    if (files.length > limit) return files.sublist(0, limit);
    return files;
  }

  Future<String> uploadBackup(
    WebDavConfig config,
    String content, {
    DateTime? now,
  }) async {
    final base = _requireBase(config);
    await _ensureDirectoryIfMissing(config, base);
    final name =
        '$backupPrefix${_timestamp(now ?? DateTime.now())}$backupSuffix';
    final response = await _guard(
      () => _send(
        'PUT',
        '$base$name',
        config,
        headers: {'Content-Type': 'application/json; charset=utf-8'},
        data: content,
      ),
    );
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) throw _statusError(status);
    return name;
  }

  Future<void> _ensureDirectoryIfMissing(
    WebDavConfig config,
    String base,
  ) async {
    final probe = await _guard(
      () => _send('PROPFIND', base, config, headers: {'Depth': '0'}),
    );
    final status = probe.statusCode ?? 0;
    if (status == 200 || status == 207) return;
    if (status == 404) {
      await _ensureDirectory(config, base);
      return;
    }
    throw _statusError(status);
  }

  Future<WebDavFile?> latestBackup(WebDavConfig config) async {
    final files = await listBackups(config, limit: 1);
    return files.isEmpty ? null : files.first;
  }

  Future<String> downloadBackup(WebDavConfig config, String fileName) async {
    final base = _requireBase(config);
    final response = await _guard(
      () => _send('GET', '$base${Uri.encodeComponent(fileName)}', config),
    );
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) throw _statusError(status);
    final body = response.data?.toString() ?? '';
    if (body.trim().isEmpty) throw WebDavException('云端备份文件是空的');
    return body;
  }

  String _requireBase(WebDavConfig config) {
    final base = normalizeWebDavUrl(config.url);
    if (base.isEmpty) throw WebDavException('请先填写 WebDAV 地址');
    final uri = Uri.tryParse(base);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw WebDavException('WebDAV 地址需以 http:// 或 https:// 开头');
    }
    return base;
  }

  Future<Response<dynamic>> _guard(
    Future<Response<dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status != null) throw _statusError(status);
      throw WebDavException('无法连接 WebDAV 服务器，请检查地址和网络');
    } on WebDavException {
      rethrow;
    } catch (_) {
      throw WebDavException('WebDAV 请求失败，请稍后重试');
    }
  }

  WebDavException _statusError(int status) {
    if (status == 401 || status == 403) {
      return WebDavException('WebDAV 认证失败，请检查用户名和密码');
    }
    if (status == 404) {
      return WebDavException('找不到 WebDAV 目录，请检查地址');
    }
    if (status == 405) {
      return WebDavException('WebDAV 服务器不允许该操作');
    }
    if (status == 507) {
      return WebDavException('WebDAV 空间不足');
    }
    return WebDavException('WebDAV 请求失败（HTTP $status）');
  }

  static String _timestamp(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}${two(time.month)}${two(time.day)}-'
        '${two(time.hour)}${two(time.minute)}${two(time.second)}';
  }

  /// Extracts backup `.json` files from a PROPFIND multistatus response.
  /// Namespace prefixes (`d:`, `D:`, none) are all accepted.
  static List<WebDavFile> parsePropfind(String xml) {
    final files = <WebDavFile>[];
    final responsePattern = RegExp(
      r'<(?:[A-Za-z0-9]+:)?response\b[\s\S]*?</(?:[A-Za-z0-9]+:)?response>',
      caseSensitive: false,
    );
    final hrefPattern = RegExp(
      r'<(?:[A-Za-z0-9]+:)?href\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9]+:)?href>',
      caseSensitive: false,
    );
    final modifiedPattern = RegExp(
      r'<(?:[A-Za-z0-9]+:)?getlastmodified\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9]+:)?getlastmodified>',
      caseSensitive: false,
    );
    final sizePattern = RegExp(
      r'<(?:[A-Za-z0-9]+:)?getcontentlength\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9]+:)?getcontentlength>',
      caseSensitive: false,
    );

    for (final match in responsePattern.allMatches(xml)) {
      final block = match.group(0)!;
      final hrefMatch = hrefPattern.firstMatch(block);
      if (hrefMatch == null) continue;
      var href = _decodeXml(hrefMatch.group(1)!.trim());
      try {
        href = Uri.decodeFull(href);
      } catch (_) {
        // Keep the raw href when percent-decoding fails.
      }
      final trimmed = href.replaceAll(RegExp(r'/+$'), '');
      final name = trimmed.substring(trimmed.lastIndexOf('/') + 1);
      if (!name.startsWith(backupPrefix) || !name.endsWith(backupSuffix)) {
        continue;
      }
      final modifiedMatch = modifiedPattern.firstMatch(block);
      final modified = modifiedMatch == null
          ? null
          : _parseDate(modifiedMatch.group(1)!.trim());
      final sizeMatch = sizePattern.firstMatch(block);
      final size = sizeMatch == null
          ? null
          : int.tryParse(sizeMatch.group(1)!.trim());
      files.add(WebDavFile(name: name, lastModified: modified, size: size));
    }

    files.sort((a, b) {
      final byName = b.name.compareTo(a.name);
      if (byName != 0) return byName;
      final aTime = a.lastModified ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bTime = b.lastModified ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bTime.compareTo(aTime);
    });
    return files;
  }

  /// WebDAV servers commonly return RFC 1123 dates ("Wed, 15 Jan 2026
  /// 12:00:00 GMT"), which [DateTime.tryParse] does not accept.
  static DateTime? _parseDate(String raw) {
    final iso = DateTime.tryParse(raw);
    if (iso != null) return iso;
    final match = RegExp(
      r'(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})',
    ).firstMatch(raw);
    if (match == null) return null;
    const months = {
      'jan': 1,
      'feb': 2,
      'mar': 3,
      'apr': 4,
      'may': 5,
      'jun': 6,
      'jul': 7,
      'aug': 8,
      'sep': 9,
      'oct': 10,
      'nov': 11,
      'dec': 12,
    };
    final month = months[match.group(2)!.toLowerCase()];
    if (month == null) return null;
    return DateTime.utc(
      int.parse(match.group(3)!),
      month,
      int.parse(match.group(1)!),
      int.parse(match.group(4)!),
      int.parse(match.group(5)!),
      int.parse(match.group(6)!),
    );
  }

  static String _decodeXml(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");
}
