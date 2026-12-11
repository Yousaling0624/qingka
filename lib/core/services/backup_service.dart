import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../db/app_database.dart';

class BackupException implements Exception {
  BackupException(this.message);
  final String message;

  @override
  String toString() => message;
}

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

    return {
      'app': 'qingka',
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'profile': profiles.map((row) => row.toJson()).toList(),
      'targets': targets.map((row) => row.toJson()).toList(),
      'foods': foods.map((row) => row.toJson()).toList(),
      'mealEntries': entries.map((row) => row.toJson()).toList(),
      'weightLogs': weights.map((row) => row.toJson()).toList(),
      'healthSamples': health.map((row) => row.toJson()).toList(),
      'settings': settings.map((row) => row.toJson()).toList(),
      'fastingSessions': fasting.map((row) => row.toJson()).toList(),
    };
  }

  Future<void> shareBackup() async {
    final data = await exportData();
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/qingka-backup-${DateTime.now().millisecondsSinceEpoch}.json',
    );
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
    );
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: '轻卡数据备份',
        subject: '轻卡数据备份',
      ),
    );
  }

  Future<void> importFromJson(String content) async {
    dynamic decoded;
    try {
      decoded = jsonDecode(content);
    } catch (_) {
      throw BackupException('文件不是有效的 JSON');
    }
    if (decoded is! Map) {
      throw BackupException('备份格式不正确');
    }
    final data = Map<String, dynamic>.from(decoded);
    if (data['app'] != 'qingka') {
      throw BackupException('这不是轻卡的备份文件');
    }
    final version = data['version'];
    if (version is num && version > 1) {
      throw BackupException('备份版本过新（v$version），请升级 App');
    }

    final profiles = _parseList(
      data['profile'],
      (json) => Profile.fromJson(json),
    );
    if (profiles.isEmpty) {
      throw BackupException('备份里没有个人资料');
    }
    final targets = _parseList(
      data['targets'],
      (json) => Target.fromJson(json),
    );
    final foods = _parseList(
      data['foods'],
      (json) => Food.fromJson(json),
    );
    final entries = _parseList(
      data['mealEntries'],
      (json) => MealEntry.fromJson(json),
    );
    final weights = _parseList(
      data['weightLogs'],
      (json) => WeightLog.fromJson(json),
    );
    final health = _parseList(
      data['healthSamples'],
      (json) => HealthSample.fromJson(json),
    );
    final settings = _parseList(
      data['settings'],
      (json) => AppSetting.fromJson(json),
    );
    final fasting = _parseList(
      data['fastingSessions'],
      (json) => FastingSession.fromJson(json),
    );

    await db.clearAllData();
    await db.transaction(() async {
      await db.into(db.profiles).insert(profiles.first.copyWith(id: 1));
      for (final row in targets) {
        await db.into(db.targets).insert(row);
      }
      for (final row in foods) {
        await db.into(db.foods).insert(row);
      }
      for (final row in entries) {
        await db.into(db.mealEntries).insert(row);
      }
      for (final row in weights) {
        await db.into(db.weightLogs).insert(row);
      }
      for (final row in health) {
        await db.into(db.healthSamples).insert(row);
      }
      for (final row in settings) {
        await db.into(db.appSettings).insert(row);
      }
      for (final row in fasting) {
        await db.into(db.fastingSessions).insert(row);
      }
    });
    if (foods.isEmpty) {
      await db.seedIfNeeded();
    }
  }

  List<T> _parseList<T>(
    dynamic raw,
    T Function(Map<String, dynamic>) parser,
  ) {
    if (raw is! List) return <T>[];
    final result = <T>[];
    for (final item in raw) {
      if (item is Map) {
        result.add(parser(Map<String, dynamic>.from(item)));
      }
    }
    return result;
  }
}
