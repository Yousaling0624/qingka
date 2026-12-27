import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/services/backup_codec.dart';

import '../../support/fixtures.dart';

void main() {
  BackupPayload fullPayload() {
    return BackupPayload(
      profiles: [makeProfile()],
      targets: [makeTarget()],
      foods: [makeFood()],
      entries: [makeMealEntry()],
      weights: [makeWeightLog()],
      health: [makeHealthSample()],
      settings: [makeSetting(key: 'ai.model', value: 'qwen3-vl-plus')],
      fasting: [makeFastingSession()],
      weightPlans: [
        makePlan(),
        makePlan(
          id: 'plan-0',
          name: '减脂计划 0',
          isActive: false,
          endedAt: DateTime(2026, 1, 15),
        ),
      ],
    );
  }

  Map<String, dynamic> encodeFull(BackupPayload payload, DateTime exportedAt) {
    return BackupCodec.encode(
      profiles: payload.profiles,
      targets: payload.targets,
      foods: payload.foods,
      entries: payload.entries,
      weights: payload.weights,
      health: payload.health,
      settings: payload.settings,
      fasting: payload.fasting,
      weightPlans: payload.weightPlans,
      exportedAt: exportedAt,
    );
  }

  test('encode writes the public document header and all collections', () {
    final exportedAt = DateTime.utc(2026, 1, 2, 3, 4, 5);
    final data = encodeFull(fullPayload(), exportedAt);

    expect(data['app'], 'qingka');
    expect(data['version'], 3);
    expect(data['exportedAt'], exportedAt.toIso8601String());
    expect(data['profile'], isA<List<dynamic>>());
    expect(data['targets'], isA<List<dynamic>>());
    expect(data['foods'], isA<List<dynamic>>());
    expect(data['mealEntries'], isA<List<dynamic>>());
    expect(data['weightLogs'], isA<List<dynamic>>());
    expect(data['healthSamples'], isA<List<dynamic>>());
    expect(data['settings'], isA<List<dynamic>>());
    expect(data['fastingSessions'], isA<List<dynamic>>());
    expect(data['goalMilestones'], isA<List<dynamic>>());
    expect(data['weightPlans'], isA<List<dynamic>>());
  });

  test('encode falls back to the injected clock for exportedAt', () {
    final fixed = DateTime.utc(2026, 4, 5, 6, 7, 8);
    final data = BackupCodec.encode(
      profiles: const [],
      targets: const [],
      foods: const [],
      entries: const [],
      weights: const [],
      health: const [],
      settings: const [],
      fasting: const [],
      clock: () => fixed,
    );
    expect(data['exportedAt'], fixed.toIso8601String());
  });

  test('round-trips goal milestone records', () {
    final milestone = GoalMilestone(
      id: 'weight-25',
      kind: 'weight',
      percent: 25,
      label: '25%',
      targetWeightKg: 72.5,
      achievedWeightKg: 72.4,
      goalWeightKg: 65,
      achievedAt: DateTime(2026, 1, 10),
      createdAt: DateTime(2026, 1, 10),
    );
    final encoded = BackupCodec.encode(
      profiles: [makeProfile()],
      targets: const [],
      foods: const [],
      entries: const [],
      weights: const [],
      health: const [],
      settings: const [],
      fasting: const [],
      goalMilestones: [milestone],
    );
    final decoded = BackupCodec.decode(jsonEncode(encoded));

    expect(decoded.goalMilestones, hasLength(1));
    expect(decoded.goalMilestones.single.id, 'weight-25');
    expect(decoded.goalMilestones.single.percent, 25);
    expect(decoded.goalMilestones.single.achievedAt, DateTime(2026, 1, 10));
  });

  test('round-trips all backup rows through JSON', () {
    final payload = fullPayload();
    final encoded = encodeFull(payload, DateTime(2026, 1, 2));
    final decoded = BackupCodec.decode(jsonEncode(encoded));

    expect(decoded.profiles.single.toJson(), payload.profiles.single.toJson());
    expect(decoded.targets.single.toJson(), payload.targets.single.toJson());
    expect(decoded.foods.single.toJson(), payload.foods.single.toJson());
    expect(decoded.entries.single.toJson(), payload.entries.single.toJson());
    expect(decoded.weights.single.toJson(), payload.weights.single.toJson());
    expect(decoded.health.single.toJson(), payload.health.single.toJson());
    expect(decoded.settings.single.toJson(), payload.settings.single.toJson());
    expect(decoded.fasting.single.toJson(), payload.fasting.single.toJson());
    expect(decoded.weightPlans, hasLength(2));
    expect(
      decoded.weightPlans.first.toJson(),
      payload.weightPlans.first.toJson(),
    );
    expect(decoded.weightPlans.last.isActive, isFalse);
    expect(decoded.exportedAt, DateTime(2026, 1, 2));
  });

  test('does not serialize API keys from the backup payload', () {
    final data = encodeFull(
      BackupPayload(
        profiles: [makeProfile()],
        targets: const [],
        foods: const [],
        entries: const [],
        weights: const [],
        health: const [],
        settings: [
          makeSetting(key: 'ai.baseUrl', value: 'https://example.com'),
        ],
        fasting: const [],
      ),
      DateTime(2026, 1, 2),
    );
    final encoded = jsonEncode(data);

    expect(encoded, isNot(contains('apiKey')));
    expect(encoded, isNot(contains('sk-')));
  });

  test('strips device-private meal photo paths from backups', () {
    final payload = BackupPayload(
      profiles: [makeProfile()],
      targets: const [],
      foods: const [],
      entries: [makeMealEntry(photoPath: '/private/dish_photos/dish.jpg')],
      weights: const [],
      health: const [],
      settings: const [],
      fasting: const [],
    );
    final data = encodeFull(payload, DateTime(2026, 1, 2));
    final encoded = jsonEncode(data);

    expect(encoded, isNot(contains('/private/dish_photos')));
    expect(BackupCodec.decode(encoded).entries.single.photoPath, isNull);
  });

  test('drops photo paths even when decoding an older backup', () {
    final entry = makeMealEntry(photoPath: '/old/device/dish.jpg').toJson();
    final content = jsonEncode({
      'app': BackupCodec.appId,
      'version': 1,
      'profile': [makeProfile().toJson()],
      'mealEntries': [entry],
    });

    final payload = BackupCodec.decode(content);

    expect(payload.entries.single.photoPath, isNull);
  });

  test('accepts a minimal document and defaults missing lists to empty', () {
    final content = jsonEncode({
      'app': 'qingka',
      'version': 1,
      'profile': [makeProfile().toJson()],
    });

    final payload = BackupCodec.decode(content);

    expect(payload.profiles, hasLength(1));
    expect(payload.targets, isEmpty);
    expect(payload.foods, isEmpty);
    expect(payload.entries, isEmpty);
    expect(payload.weights, isEmpty);
    expect(payload.health, isEmpty);
    expect(payload.settings, isEmpty);
    expect(payload.fasting, isEmpty);
    expect(payload.goalMilestones, isEmpty);
    expect(payload.weightPlans, isEmpty);
  });

  test('ignores non-map items in a collection', () {
    final content = jsonEncode({
      'app': 'qingka',
      'version': 1,
      'profile': [makeProfile().toJson(), 'not a map', 42],
    });

    final payload = BackupCodec.decode(content);

    expect(payload.profiles, hasLength(1));
  });

  test('rejects invalid JSON', () {
    expect(
      () => BackupCodec.decode('not json'),
      throwsA(
        isA<BackupException>().having(
          (error) => error.message,
          'message',
          '文件不是有效的 JSON',
        ),
      ),
    );
  });

  test('rejects a non-object document', () {
    expect(
      () => BackupCodec.decode('[]'),
      throwsA(
        isA<BackupException>().having(
          (error) => error.message,
          'message',
          '备份格式不正确',
        ),
      ),
    );
  });

  test('rejects a backup from another app', () {
    final content = jsonEncode({'app': 'other', 'version': 1});
    expect(
      () => BackupCodec.decode(content),
      throwsA(
        isA<BackupException>().having(
          (error) => error.message,
          'message',
          '这不是轻卡的备份文件',
        ),
      ),
    );
  });

  test('rejects a newer backup version', () {
    final content = jsonEncode({
      'app': 'qingka',
      'version': 4,
      'profile': [makeProfile().toJson()],
    });
    expect(
      () => BackupCodec.decode(content),
      throwsA(
        isA<BackupException>().having(
          (error) => error.message,
          'message',
          '备份版本过新（v4），请升级 App',
        ),
      ),
    );
  });

  test('imports a v1 backup without units columns', () {
    final food = makeFood().toJson()..remove('unitsJson');
    final entry = makeMealEntry().toJson()
      ..remove('unitLabel')
      ..remove('unitGrams')
      ..remove('unitAmount');
    final content = jsonEncode({
      'app': 'qingka',
      'version': 1,
      'profile': [makeProfile().toJson()],
      'foods': [food],
      'mealEntries': [entry],
    });

    final payload = BackupCodec.decode(content);

    expect(payload.foods.single.unitsJson, '[]');
    expect(payload.entries.single.unitLabel, '');
    expect(payload.entries.single.unitGrams, isNull);
    expect(payload.entries.single.unitAmount, isNull);
    expect(payload.entries.single.calories, makeMealEntry().calories);
  });

  test('rejects a backup without a profile', () {
    final content = jsonEncode({'app': 'qingka', 'version': 1, 'profile': []});
    expect(
      () => BackupCodec.decode(content),
      throwsA(
        isA<BackupException>().having(
          (error) => error.message,
          'message',
          '备份里没有个人资料',
        ),
      ),
    );
  });
}
