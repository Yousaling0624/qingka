import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Stores the last synced snapshot used as the three-way merge base.
abstract class SyncBaseStore {
  Future<String?> read();
  Future<void> write(String content);
  Future<void> clear();
}

/// Keeps the base snapshot in the app support directory (never in backups).
class FileSyncBaseStore implements SyncBaseStore {
  FileSyncBaseStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directoryProvider;

  static const _fileName = 'qingka_webdav_sync_base.json';

  Future<File> _file() async {
    final dir = await _directoryProvider();
    return File('${dir.path}/$_fileName');
  }

  @override
  Future<String?> read() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String content) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
  }

  @override
  Future<void> clear() async {
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // A missing or locked base file simply forces a fresh merge next time.
    }
  }
}
