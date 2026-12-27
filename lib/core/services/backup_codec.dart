import 'dart:convert';

import '../db/app_database.dart';

class BackupException implements Exception {
  BackupException(this.message);
  final String message;

  @override
  String toString() => message;
}

class BackupPayload {
  const BackupPayload({
    required this.profiles,
    required this.targets,
    required this.foods,
    required this.entries,
    required this.weights,
    required this.health,
    required this.settings,
    required this.fasting,
    this.goalMilestones = const [],
    this.weightPlans = const [],
    this.exportedAt,
  });

  final List<Profile> profiles;
  final List<Target> targets;
  final List<Food> foods;
  final List<MealEntry> entries;
  final List<WeightLog> weights;
  final List<HealthSample> health;
  final List<AppSetting> settings;
  final List<FastingSession> fasting;
  final List<GoalMilestone> goalMilestones;
  final List<WeightPlan> weightPlans;
  final DateTime? exportedAt;

  BackupPayload copyWith({
    List<Profile>? profiles,
    List<Target>? targets,
    List<Food>? foods,
    List<MealEntry>? entries,
    List<WeightLog>? weights,
    List<HealthSample>? health,
    List<AppSetting>? settings,
    List<FastingSession>? fasting,
    List<GoalMilestone>? goalMilestones,
    List<WeightPlan>? weightPlans,
    DateTime? exportedAt,
  }) {
    return BackupPayload(
      profiles: profiles ?? this.profiles,
      targets: targets ?? this.targets,
      foods: foods ?? this.foods,
      entries: entries ?? this.entries,
      weights: weights ?? this.weights,
      health: health ?? this.health,
      settings: settings ?? this.settings,
      fasting: fasting ?? this.fasting,
      goalMilestones: goalMilestones ?? this.goalMilestones,
      weightPlans: weightPlans ?? this.weightPlans,
      exportedAt: exportedAt ?? this.exportedAt,
    );
  }
}

/// Pure JSON encoding/decoding for backup files.
///
/// Keeping this separate from [BackupService] makes the wire format testable
/// without opening a database.
class BackupCodec {
  const BackupCodec._();

  static const appId = 'qingka';
  static const version = 3;

  static Map<String, dynamic> encode({
    required List<Profile> profiles,
    required List<Target> targets,
    required List<Food> foods,
    required List<MealEntry> entries,
    required List<WeightLog> weights,
    required List<HealthSample> health,
    required List<AppSetting> settings,
    required List<FastingSession> fasting,
    List<GoalMilestone> goalMilestones = const [],
    List<WeightPlan> weightPlans = const [],
    DateTime? exportedAt,
    DateTime Function()? clock,
  }) {
    return {
      'app': appId,
      'version': version,
      'exportedAt': (exportedAt ?? (clock ?? DateTime.now)()).toIso8601String(),
      'profile': profiles.map((row) => row.toJson()).toList(),
      'targets': targets.map((row) => row.toJson()).toList(),
      'foods': foods.map((row) => row.toJson()).toList(),
      'mealEntries': entries.map(_entryJson).toList(),
      'weightLogs': weights.map((row) => row.toJson()).toList(),
      'healthSamples': health.map((row) => row.toJson()).toList(),
      'settings': settings.map((row) => row.toJson()).toList(),
      'fastingSessions': fasting.map((row) => row.toJson()).toList(),
      'goalMilestones': goalMilestones.map((row) => row.toJson()).toList(),
      'weightPlans': weightPlans.map((row) => row.toJson()).toList(),
    };
  }

  /// Encodes an already decoded [BackupPayload], e.g. after a sync merge.
  static Map<String, dynamic> encodePayload(
    BackupPayload payload, {
    DateTime? exportedAt,
    DateTime Function()? clock,
  }) {
    return encode(
      profiles: payload.profiles,
      targets: payload.targets,
      foods: payload.foods,
      entries: payload.entries,
      weights: payload.weights,
      health: payload.health,
      settings: payload.settings,
      fasting: payload.fasting,
      goalMilestones: payload.goalMilestones,
      weightPlans: payload.weightPlans,
      exportedAt: exportedAt,
      clock: clock,
    );
  }

  static BackupPayload decode(String content) {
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
    if (data['app'] != appId) {
      throw BackupException('这不是轻卡的备份文件');
    }
    final backupVersion = data['version'];
    if (backupVersion is num && backupVersion > version) {
      throw BackupException('备份版本过新（v$backupVersion），请升级 App');
    }

    final profiles = _parseList(
      data['profile'],
      (json) => Profile.fromJson(json),
    );
    if (profiles.isEmpty) {
      throw BackupException('备份里没有个人资料');
    }
    return BackupPayload(
      profiles: profiles,
      targets: _parseList(data['targets'], (json) => Target.fromJson(json)),
      foods: _parseList(
        data['foods'],
        (json) => Food.fromJson(_withFoodDefaults(json)),
      ),
      entries: _parseList(
        data['mealEntries'],
        (json) => MealEntry.fromJson(_withEntryDefaults(json)),
      ),
      weights: _parseList(
        data['weightLogs'],
        (json) => WeightLog.fromJson(json),
      ),
      health: _parseList(
        data['healthSamples'],
        (json) => HealthSample.fromJson(json),
      ),
      settings: _parseList(
        data['settings'],
        (json) => AppSetting.fromJson(json),
      ),
      fasting: _parseList(
        data['fastingSessions'],
        (json) => FastingSession.fromJson(json),
      ),
      goalMilestones: _parseList(
        data['goalMilestones'],
        (json) => GoalMilestone.fromJson(json),
      ),
      weightPlans: _parseList(
        data['weightPlans'],
        (json) => WeightPlan.fromJson(json),
      ),
      exportedAt: DateTime.tryParse('${data['exportedAt'] ?? ''}'),
    );
  }

  static List<T> _parseList<T>(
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

  /// v1 backups predate structured units. Defaults keep them importable.
  static Map<String, dynamic> _withFoodDefaults(Map<String, dynamic> json) {
    return {...json, 'unitsJson': json['unitsJson'] as String? ?? '[]'};
  }

  /// v1 entries only stored grams; unit fields are optional snapshots.
  static Map<String, dynamic> _withEntryDefaults(Map<String, dynamic> json) {
    return {
      ...json,
      'unitLabel': json['unitLabel'] as String? ?? '',
      'unitGrams': json['unitGrams'],
      'unitAmount': json['unitAmount'],
      // Dish crops live in device-private storage and are never transferred.
      'photoPath': null,
    };
  }

  static Map<String, dynamic> _entryJson(MealEntry row) {
    final json = row.toJson();
    json['photoPath'] = null;
    return json;
  }
}
