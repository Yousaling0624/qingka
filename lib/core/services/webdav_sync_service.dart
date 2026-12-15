import 'dart:convert';

import '../db/app_database.dart';
import '../models/models.dart';
import 'backup_codec.dart';
import 'backup_service.dart';
import 'sync_base_store.dart';
import 'sync_merge.dart';
import 'webdav_client.dart';
import 'webdav_config.dart';

class SyncOutcome {
  const SyncOutcome({
    required this.syncedAt,
    required this.changedLocal,
    required this.changedRemote,
    this.nothingToSync = false,
  });

  final DateTime syncedAt;

  /// True when remote data was applied to the local database.
  final bool changedLocal;

  /// True when the remote file was created or updated.
  final bool changedRemote;

  /// True when neither side had data worth writing (e.g. before onboarding).
  final bool nothingToSync;
}

/// Bidirectional WebDAV sync backed by a three-way merge.
///
/// The remote file uses the same JSON document format as manual backups, so a
/// synced file can also be imported from the backup page. A per-device base
/// snapshot records the last agreed state so deletions propagate without
/// tombstones in the database schema.
class WebDavSyncService {
  WebDavSyncService({
    required this.db,
    required this.backup,
    required this.client,
    required this.baseStore,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final BackupService backup;
  final WebDavClient client;
  final SyncBaseStore baseStore;
  final DateTime Function() _clock;

  static const _maxRounds = 4;

  Future<SyncOutcome> sync(WebDavConfig config) async {
    final base = await _readBase(config);

    for (var round = 0; round < _maxRounds; round++) {
      final localFull = await backup.loadPayload();
      final localSyncable = _syncableOnly(localFull);
      final remoteFile = await client.download(config);
      BackupPayload? remote;
      if (remoteFile != null) {
        try {
          remote = BackupCodec.decode(remoteFile.content);
        } on BackupException catch (e) {
          throw WebDavException(e.message);
        }
        remote = _syncableOnly(remote);
      }

      final merged = SyncMerger.merge(
        local: localSyncable,
        remote: remote,
        base: base,
      );
      final now = _clock();

      if (merged.payload.profiles.isEmpty && remote == null) {
        return SyncOutcome(
          syncedAt: now,
          changedLocal: false,
          changedRemote: false,
          nothingToSync: true,
        );
      }

      final remoteChanged =
          remote == null || !SyncMerger.payloadsEqual(merged.payload, remote);
      final mergedMap = BackupCodec.encodePayload(
        merged.payload,
        exportedAt: now,
      );
      final mergedContent = jsonEncode(mergedMap);

      if (remoteChanged) {
        try {
          await client.upload(config, mergedContent, etag: remoteFile?.etag);
        } on WebDavConflictException {
          if (round == _maxRounds - 1) rethrow;
          continue;
        }
      }

      if (merged.changedLocal) {
        // The user may have logged something while the network calls ran.
        // Re-read local state and restart instead of overwriting that change.
        final latestFull = await backup.loadPayload();
        if (!SyncMerger.payloadsEqual(
          _syncableOnly(latestFull),
          localSyncable,
        )) {
          continue;
        }
        final preservedSettings = latestFull.settings
            .where((row) => !SyncSettingsPolicy.isSyncable(row.key))
            .toList();
        await backup.applyPayload(
          merged.payload.copyWith(
            settings: [...merged.payload.settings, ...preservedSettings],
          ),
        );
      }
      await db.setSetting(SettingsKeys.webdavLastSyncAt, now.toIso8601String());
      await _writeBase(config, mergedMap);
      return SyncOutcome(
        syncedAt: now,
        changedLocal: merged.changedLocal,
        changedRemote: remoteChanged,
      );
    }
    throw WebDavException('同步冲突，请重试');
  }

  BackupPayload _syncableOnly(BackupPayload payload) {
    return payload.copyWith(
      settings: payload.settings
          .where((row) => SyncSettingsPolicy.isSyncable(row.key))
          .toList(),
    );
  }

  Future<BackupPayload?> _readBase(WebDavConfig config) async {
    final raw = await baseStore.read();
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final wrapper = jsonDecode(raw);
      if (wrapper is! Map) return null;
      if (wrapper['remote'] != config.remoteKey) return null;
      final data = wrapper['data'];
      if (data is! Map) return null;
      return BackupCodec.decode(jsonEncode(data));
    } catch (_) {
      // Corrupt or outdated base snapshots simply fall back to a fresh merge.
      return null;
    }
  }

  Future<void> _writeBase(
    WebDavConfig config,
    Map<String, dynamic> data,
  ) async {
    await baseStore.write(
      jsonEncode({'remote': config.remoteKey, 'data': data}),
    );
  }
}
