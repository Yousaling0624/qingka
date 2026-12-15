import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../db/app_database.dart';
import 'backup_codec.dart';
import 'milestone_service.dart';
import 'weight_plan_service.dart';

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
    final milestones = await db.getGoalMilestones();
    final plans = await db.getWeightPlans();

    return BackupCodec.encode(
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

    await db.replaceAllData(
      profile: payload.profiles.first,
      targetRows: payload.targets,
      foodRows: payload.foods,
      entryRows: payload.entries,
      weightRows: payload.weights,
      healthRows: payload.health,
      settingRows: payload.settings,
      fastingRows: payload.fasting,
      milestoneRows: payload.goalMilestones,
      planRows: payload.weightPlans,
    );
    final planService = WeightPlanService(db);
    if (payload.weightPlans.isEmpty) {
      await planService.ensureActivePlan();
    }
    final activePlan = await db.getActivePlan();
    await MilestoneService(db).syncWeightMilestones(
      goalWeightKg:
          activePlan?.goalWeightKg ?? payload.profiles.first.goalWeightKg,
      startWeightKg: activePlan?.startWeightKg,
      logs: payload.weights,
    );
    if (payload.foods.isEmpty) {
      await db.seedIfNeeded();
    }
  }
}
