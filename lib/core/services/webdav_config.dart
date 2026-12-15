import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../db/app_database.dart';
import '../models/models.dart';

/// Normalizes a WebDAV server base URL by trimming whitespace and trailing
/// slashes. The user may enter a bare host, a path such as `/dav`, or a full
/// URL; only the trailing slash is normalized here so the settings page can
/// show its own scheme validation message.
String normalizeWebDavBaseUrl(String raw) {
  return raw.trim().replaceFirst(RegExp(r'/+$'), '');
}

/// Normalizes the remote directory relative to the WebDAV base URL.
///
/// Leading/trailing slashes are stripped so callers can always join segments
/// with `/`. An empty result means the sync file lives in the base URL root.
String normalizeWebDavRemotePath(String raw) {
  var path = raw.trim().replaceAll('\\', '/');
  path = path.replaceFirst(RegExp(r'^/+'), '');
  path = path.replaceFirst(RegExp(r'/+$'), '');
  return path.split('/').where((segment) => segment.isNotEmpty).join('/');
}

bool isSupportedWebDavUrl(String raw) {
  final uri = Uri.tryParse(normalizeWebDavBaseUrl(raw));
  if (uri == null || uri.host.isEmpty) return false;
  final scheme = uri.scheme.toLowerCase();
  return scheme == 'http' || scheme == 'https';
}

class WebDavConfig {
  const WebDavConfig({
    this.baseUrl = '',
    this.username = '',
    this.password = '',
    this.remotePath = defaultRemotePath,
    this.enabled = false,
  });

  static const defaultRemotePath = 'qingka';
  static const syncFileName = 'qingka-sync.json';

  final String baseUrl;
  final String username;
  final String password;
  final String remotePath;

  /// Whether the app should sync automatically on launch, resume and while
  /// running in the foreground. Manual sync works even when this is off.
  final bool enabled;

  bool get isConfigured => normalizeWebDavBaseUrl(baseUrl).isNotEmpty;

  String get normalizedBaseUrl => normalizeWebDavBaseUrl(baseUrl);

  String get normalizedRemotePath => normalizeWebDavRemotePath(remotePath);

  /// Identifies the remote location. Stored alongside the base snapshot so a
  /// changed server/path never merges against another server's history.
  String get remoteKey => '$normalizedBaseUrl|$normalizedRemotePath';

  WebDavConfig copyWith({
    String? baseUrl,
    String? username,
    String? password,
    String? remotePath,
    bool? enabled,
  }) {
    return WebDavConfig(
      baseUrl: baseUrl ?? this.baseUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      remotePath: remotePath ?? this.remotePath,
      enabled: enabled ?? this.enabled,
    );
  }
}

/// Persists non-secret WebDAV settings in SQLite and the password in the
/// platform secure storage, matching how the AI key is handled.
class WebDavConfigStore {
  WebDavConfigStore({required this.db, FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final AppDatabase db;
  final FlutterSecureStorage _storage;

  static const passwordStorageKey = 'webdav.password';

  Future<WebDavConfig> load() async {
    final url = await db.getSetting(SettingsKeys.webdavUrl) ?? '';
    final username = await db.getSetting(SettingsKeys.webdavUsername) ?? '';
    final path =
        await db.getSetting(SettingsKeys.webdavPath) ??
        WebDavConfig.defaultRemotePath;
    final enabled = (await db.getSetting(SettingsKeys.webdavEnabled)) == 'true';
    final password = await _storage.read(key: passwordStorageKey) ?? '';
    return WebDavConfig(
      baseUrl: url,
      username: username,
      password: password,
      remotePath: path,
      enabled: enabled,
    );
  }

  Future<void> save(WebDavConfig config) async {
    await db.setSettings({
      SettingsKeys.webdavUrl: normalizeWebDavBaseUrl(config.baseUrl),
      SettingsKeys.webdavUsername: config.username.trim(),
      SettingsKeys.webdavPath: normalizeWebDavRemotePath(config.remotePath),
      SettingsKeys.webdavEnabled: config.enabled.toString(),
    });
    if (config.password.isEmpty) {
      await _storage.delete(key: passwordStorageKey);
    } else {
      await _storage.write(key: passwordStorageKey, value: config.password);
    }
  }
}
