import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../db/app_database.dart';
import 'backup_codec.dart';
import 'milestone_service.dart';
import 'settings_policy.dart';
import 'weight_plan_service.dart';

export 'backup_codec.dart' show BackupException;

class BackupService {
  BackupService(this.db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final DateTime Function() _clock;

  /// Reads every table into a typed payload. Settings are returned unfiltered
  /// so sync can split device-local keys out before uploading.
  Future<BackupPayload> loadPayload() async {
    final profiles = await db.select(db.profiles).get();
    final targets = await db.select(db.targets).get();
    final foods = await db.select(db.foods).get();
    final entries = await db.select(db.mealEntries).get();
    final weights = await db.select(db.weightLogs).get();
    final health = await db.select(db.healthSamples).get();
    final settings = await db.select(db.appSettings).get();
    final fasting = await db.select(db.fastingSessions).get();
    final milestones = await db.getGoalMilestones();
    final plans = await db.getWeightPlans();

    return BackupPayload(
      profiles: profiles,
      targets: targets,
      foods: foods,
      entries: entries,
      weights: weights,
      health: health,
      settings: settings,
      fasting: fasting,
      goalMilestones: milestones,
      weightPlans: plans,
    );
  }

  Future<Map<String, dynamic>> exportData() async {
    final payload = await loadPayload();
    // WebDAV server/account settings stay on this device and out of exports.
    // The local model tier is also device-specific: its files are never
    // transferred with a backup.
    final settings = payload.settings
        .where((row) => SettingsPolicy.isBackupable(row.key))
        .toList();
    return BackupCodec.encodePayload(
      payload.copyWith(settings: settings),
      clock: _clock,
    );
  }

  Future<void> shareBackup() async {
    final data = await exportData();
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/qingka-backup-${_clock().millisecondsSinceEpoch}.json',
    );
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: '轻卡数据备份', subject: '轻卡数据备份'),
    );
  }

  Future<void> importFromJson(String content) async {
    final payload = BackupCodec.decode(content);
    final currentSettings = await db.select(db.appSettings).get();
    final localDeviceSettings = currentSettings
        .where((row) => SettingsPolicy.shouldPreserveOnImport(row.key))
        .toList();
    final importedSettings = payload.settings
        .where((row) => SettingsPolicy.isBackupable(row.key))
        .toList();
    await applyPayload(
      payload.copyWith(settings: [...importedSettings, ...localDeviceSettings]),
    );
  }

  /// Replaces all local data with [payload] in one transaction, then repairs
  /// derived rows (active plan, milestones) and reconciles bundled foods.
  Future<void> applyPayload(BackupPayload payload) async {
    final localPhotos = {
      for (final entry in await db.select(db.mealEntries).get())
        if (entry.photoPath != null) entry.id: entry.photoPath!,
    };
    final entries = [
      for (final entry in payload.entries)
        localPhotos.containsKey(entry.id)
            ? entry.copyWith(photoPath: Value(localPhotos[entry.id]))
            : entry,
    ];
    final normalizeFoodIds = payload.foods.any(
      AppDatabase.needsBundledIdNormalization,
    );
    await db.replaceAllData(
      profile: payload.profiles.first,
      targetRows: payload.targets,
      foodRows: payload.foods,
      entryRows: entries,
      weightRows: payload.weights,
      healthRows: payload.health,
      settingRows: payload.settings,
      fastingRows: payload.fasting,
      milestoneRows: payload.goalMilestones,
      planRows: payload.weightPlans,
    );
    final planService = WeightPlanService(db, clock: _clock);
    if (payload.weightPlans.isEmpty) {
      await planService.ensureActivePlan();
    }
    final activePlan = await db.getActivePlan();
    await MilestoneService(db, clock: _clock).syncWeightMilestones(
      goalWeightKg:
          activePlan?.goalWeightKg ?? payload.profiles.first.goalWeightKg,
      startWeightKg: activePlan?.startWeightKg,
      logs: payload.weights,
    );
    if (normalizeFoodIds) await db.stabilizeBundledFoodIds();
    await db.seedIfNeeded();
  }
}
