import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../db/app_database.dart';
import 'backup_codec.dart';

export 'backup_codec.dart' show BackupException;

class BackupService {
  BackupService(this.db);

  final AppDatabase db;

  Future<Map<String, dynamic>> exportData() async {
    final profiles = await db.select(db.profiles).get();
    final targets = await db.select(db.targets).get();
    final foods = await db.select(db.foods).get();
    final entries = await db.select(db.mealEntries).get();
    final weights = await db.select(db.weightLogs).get();
    final health = await db.select(db.healthSamples).get();
    final settings = await db.select(db.appSettings).get();
    final fasting = await db.select(db.fastingSessions).get();

    return BackupCodec.encode(
      profiles: profiles,
      targets: targets,
      foods: foods,
      entries: entries,
      weights: weights,
      health: health,
      settings: settings,
      fasting: fasting,
    );
  }

  Future<void> shareBackup() async {
    final data = await exportData();
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/qingka-backup-${DateTime.now().millisecondsSinceEpoch}.json',
    );
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: '轻卡数据备份', subject: '轻卡数据备份'),
    );
  }

  Future<void> importFromJson(String content) async {
    final payload = BackupCodec.decode(content);

    await db.clearAllData();
    await db.transaction(() async {
      await db.into(db.profiles).insert(payload.profiles.first.copyWith(id: 1));
      for (final row in payload.targets) {
        await db.into(db.targets).insert(row);
      }
      for (final row in payload.foods) {
        await db.into(db.foods).insert(row);
      }
      for (final row in payload.entries) {
        await db.into(db.mealEntries).insert(row);
      }
      for (final row in payload.weights) {
        await db.into(db.weightLogs).insert(row);
      }
      for (final row in payload.health) {
        await db.into(db.healthSamples).insert(row);
      }
      for (final row in payload.settings) {
        await db.into(db.appSettings).insert(row);
      }
      for (final row in payload.fasting) {
        await db.into(db.fastingSessions).insert(row);
      }
    });
    if (payload.foods.isEmpty) {
      await db.seedIfNeeded();
    }
  }
}
