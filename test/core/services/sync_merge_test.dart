import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/backup_codec.dart';
import 'package:qingka/core/services/sync_merge.dart';

import '../../support/fixtures.dart';

BackupPayload payload({
  List<dynamic> profiles = const [],
  List<dynamic> targets = const [],
  List<dynamic> foods = const [],
  List<dynamic> entries = const [],
  List<dynamic> weights = const [],
  List<dynamic> health = const [],
  List<dynamic> settings = const [],
  List<dynamic> fasting = const [],
  List<dynamic> milestones = const [],
  List<dynamic> plans = const [],
}) {
  return BackupPayload(
    profiles: profiles.cast(),
    targets: targets.cast(),
    foods: foods.cast(),
    entries: entries.cast(),
    weights: weights.cast(),
    health: health.cast(),
    settings: settings.cast(),
    fasting: fasting.cast(),
    goalMilestones: milestones.cast(),
    weightPlans: plans.cast(),
  );
}

void main() {
  test('first sync merges local and remote additions', () {
    final local = payload(
      profiles: [makeProfile()],
      foods: [makeFood(id: 'f-local', name: '米饭')],
      entries: [makeMealEntry(id: 'e-local')],
    );
    final remote = payload(
      profiles: [makeProfile()],
      foods: [makeFood(id: 'f-remote', name: '鸡蛋')],
      entries: [makeMealEntry(id: 'e-remote')],
    );

    final result = SyncMerger.merge(local: local, remote: remote, base: null);

    expect(result.payload.foods.map((f) => f.name), ['米饭', '鸡蛋']);
    expect(result.payload.entries.map((e) => e.id), ['e-local', 'e-remote']);
    expect(result.changedLocal, isTrue);
    expect(result.changedRemote, isTrue);
  });

  test('unchanged rows stay equal to both sides', () {
    final shared = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      entries: [makeMealEntry()],
      settings: [makeSetting(key: SettingsKeys.preferencesAvoid, value: '香菜')],
    );
    final result = SyncMerger.merge(
      local: shared,
      remote: shared,
      base: shared,
    );

    expect(result.changedLocal, isFalse);
    expect(result.changedRemote, isFalse);
    expect(SyncMerger.payloadsEqual(result.payload, shared), isTrue);
  });

  test('local deletion propagates to remote when remote is unchanged', () {
    final base = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      entries: [
        makeMealEntry(id: 'e1'),
        makeMealEntry(id: 'e2'),
      ],
    );
    final local = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      entries: [makeMealEntry(id: 'e2')],
    );

    final result = SyncMerger.merge(local: local, remote: base, base: base);

    expect(result.payload.entries.map((e) => e.id), ['e2']);
    expect(result.changedRemote, isTrue);
    expect(result.changedLocal, isFalse);
  });

  test('remote deletion propagates locally when local is unchanged', () {
    final base = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      entries: [
        makeMealEntry(id: 'e1'),
        makeMealEntry(id: 'e2'),
      ],
    );
    final remote = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      entries: [makeMealEntry(id: 'e2')],
    );

    final result = SyncMerger.merge(local: base, remote: remote, base: base);

    expect(result.payload.entries.map((e) => e.id), ['e2']);
    expect(result.changedLocal, isTrue);
    expect(result.changedRemote, isFalse);
  });

  test('concurrent edits resolve to the newer updatedAt', () {
    final base = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      entries: [
        makeMealEntry(id: 'e1', grams: 100, updatedAt: DateTime(2026, 1, 10)),
      ],
    );
    final local = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      entries: [
        makeMealEntry(id: 'e1', grams: 150, updatedAt: DateTime(2026, 1, 12)),
      ],
    );
    final remote = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      entries: [
        makeMealEntry(id: 'e1', grams: 200, updatedAt: DateTime(2026, 1, 11)),
      ],
    );

    final result = SyncMerger.merge(local: local, remote: remote, base: base);

    expect(result.payload.entries.single.grams, 150);
    expect(result.changedRemote, isTrue);
    expect(result.changedLocal, isFalse);
  });

  test('concurrent deletion and edit keeps the edited row', () {
    final base = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      entries: [makeMealEntry(id: 'e1', grams: 100)],
    );
    final local = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      entries: [],
    );
    final remote = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      entries: [
        makeMealEntry(id: 'e1', grams: 180, updatedAt: DateTime(2026, 1, 20)),
      ],
    );

    final result = SyncMerger.merge(local: local, remote: remote, base: base);

    expect(result.payload.entries.single.grams, 180);
    expect(result.changedLocal, isTrue);
  });

  test(
    'bundled seed foods converge on deterministic ids and remap entries',
    () {
      final local = payload(
        profiles: [makeProfile()],
        foods: [makeFood(id: 'food-local', name: '米饭')],
        entries: [makeMealEntry(id: 'e1', foodId: 'food-local')],
      );
      final remote = payload(
        profiles: [makeProfile()],
        foods: [
          makeFood(
            id: 'food-remote',
            name: '米饭',
          ).copyWith(updatedAt: DateTime(2026, 2, 1)),
        ],
        entries: [makeMealEntry(id: 'e2', foodId: 'food-remote')],
      );

      final result = SyncMerger.merge(local: local, remote: remote, base: null);
      final stableId = AppDatabase.seededFoodId('米饭');

      expect(result.payload.foods, hasLength(1));
      expect(result.payload.foods.single.id, stableId);
      expect(result.payload.entries.map((entry) => entry.foodId).toSet(), {
        stableId,
      });
    },
  );

  test('same-name custom foods keep distinct ids and entry references', () {
    final local = payload(
      profiles: [makeProfile()],
      foods: [
        makeFood(
          id: 'custom-local',
          name: '自制拌饭',
          source: 'custom',
          isCustom: true,
        ),
      ],
      entries: [makeMealEntry(id: 'e-local', foodId: 'custom-local')],
    );
    final remote = payload(
      profiles: [makeProfile()],
      foods: [
        makeFood(
          id: 'custom-remote',
          name: '自制拌饭',
          source: 'custom',
          isCustom: true,
        ),
      ],
      entries: [makeMealEntry(id: 'e-remote', foodId: 'custom-remote')],
    );

    final result = SyncMerger.merge(local: local, remote: remote, base: null);

    expect(result.payload.foods.map((food) => food.id).toSet(), {
      'custom-local',
      'custom-remote',
    });
    expect(result.payload.entries.map((entry) => entry.foodId).toSet(), {
      'custom-local',
      'custom-remote',
    });
  });

  test('renaming a custom food keeps its identity and history link', () {
    final base = payload(
      profiles: [makeProfile()],
      foods: [
        makeFood(id: 'custom-1', name: '炒饭', source: 'custom', isCustom: true),
      ],
      entries: [makeMealEntry(id: 'e1', foodId: 'custom-1')],
    );
    final local = payload(
      profiles: [makeProfile()],
      foods: [
        makeFood(
          id: 'custom-1',
          name: '蛋炒饭',
          source: 'custom',
          isCustom: true,
        ).copyWith(updatedAt: DateTime(2026, 2, 1)),
      ],
      entries: [makeMealEntry(id: 'e1', foodId: 'custom-1')],
    );

    final result = SyncMerger.merge(local: local, remote: base, base: base);

    expect(result.payload.foods.single.id, 'custom-1');
    expect(result.payload.foods.single.name, '蛋炒饭');
    expect(result.payload.entries.single.foodId, 'custom-1');
  });

  test('targets dedupe by effectiveFrom and renumber ids', () {
    final local = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      targets: [
        makeTarget(id: 1).copyWith(effectiveFrom: DateTime(2026, 1, 1)),
        makeTarget(id: 2).copyWith(effectiveFrom: DateTime(2026, 1, 10)),
      ],
    );
    final remote = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      targets: [
        makeTarget(
          id: 9,
          calories: 1700,
        ).copyWith(effectiveFrom: DateTime(2026, 1, 1)),
        makeTarget(
          id: 8,
          calories: 1600,
        ).copyWith(effectiveFrom: DateTime(2026, 1, 15)),
      ],
    );

    final result = SyncMerger.merge(local: local, remote: remote, base: null);

    final targets = result.payload.targets;
    expect(targets, hasLength(3));
    expect(targets.map((t) => t.id), [1, 2, 3]);
    expect(targets.map((t) => t.effectiveFrom), [
      DateTime(2026, 1, 1),
      DateTime(2026, 1, 10),
      DateTime(2026, 1, 15),
    ]);
    // Both sides changed the 1/1 target; tie on updatedAt falls back to the
    // deterministic canonical comparison, so both devices converge.
    final canonicalA = SyncMerger.merge(
      local: local,
      remote: remote,
      base: null,
    ).payload.targets.first.calories;
    final canonicalB = SyncMerger.merge(
      local: remote,
      remote: local,
      base: null,
    ).payload.targets.first.calories;
    expect(canonicalA, canonicalB);
  });

  test('device-local settings are excluded and syncable settings merge', () {
    final local = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      settings: [
        makeSetting(key: SettingsKeys.aiModel, value: 'deepseek-chat'),
        makeSetting(key: SettingsKeys.preferencesAvoid, value: '香菜'),
        makeSetting(key: SettingsKeys.reduceGlass, value: 'true'),
        makeSetting(key: SettingsKeys.webdavUrl, value: 'https://a.example'),
        makeSetting(key: SettingsKeys.aiCopyDate, value: '2026-01-15'),
        makeSetting(key: SettingsKeys.remindersEnabled, value: 'true'),
        makeSetting(key: SettingsKeys.aiEngine, value: 'local'),
        makeSetting(key: SettingsKeys.localModelSource, value: 'huggingFace'),
        makeSetting(key: SettingsKeys.localModelLoraEnabled, value: 'false'),
        makeSetting(key: SettingsKeys.localModelLoraScale, value: '0.70'),
      ],
    );
    final remote = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      settings: [
        makeSetting(key: SettingsKeys.aiModel, value: 'gpt-4o-mini'),
        makeSetting(key: SettingsKeys.preferencesAvoid, value: '花生'),
        makeSetting(key: SettingsKeys.reduceGlass, value: 'false'),
        makeSetting(key: SettingsKeys.webdavUrl, value: 'https://b.example'),
      ],
    );

    final result = SyncMerger.merge(local: local, remote: remote, base: null);
    final values = {
      for (final setting in result.payload.settings) setting.key: setting.value,
    };

    expect(values.keys, isNot(contains(SettingsKeys.reduceGlass)));
    expect(values.keys, isNot(contains(SettingsKeys.webdavUrl)));
    expect(values.keys, isNot(contains(SettingsKeys.aiCopyDate)));
    expect(values.keys, isNot(contains(SettingsKeys.remindersEnabled)));
    expect(values.keys, isNot(contains(SettingsKeys.aiEngine)));
    expect(values.keys, isNot(contains(SettingsKeys.localModelSource)));
    expect(values.keys, isNot(contains(SettingsKeys.localModelLoraEnabled)));
    expect(values.keys, isNot(contains(SettingsKeys.localModelLoraScale)));
    expect(values[SettingsKeys.preferencesAvoid], isNotNull);
    expect(values[SettingsKeys.aiModel], isNotNull);
  });

  test(
    'settings policy keeps AI credentials config and fasting preferences',
    () {
      expect(SyncSettingsPolicy.isSyncable(SettingsKeys.aiBaseUrl), isTrue);
      expect(SyncSettingsPolicy.isSyncable(SettingsKeys.aiModel), isTrue);
      expect(
        SyncSettingsPolicy.isSyncable(SettingsKeys.fastingEnabled),
        isTrue,
      );
      expect(SyncSettingsPolicy.isSyncable(SettingsKeys.goalMode), isTrue);
      expect(SyncSettingsPolicy.isSyncable(SettingsKeys.webdavUrl), isFalse);
      expect(SyncSettingsPolicy.isSyncable(SettingsKeys.demoHealth), isFalse);
      expect(SyncSettingsPolicy.isSyncable('reminders.lunch.enabled'), isFalse);
      expect(SyncSettingsPolicy.isSyncable('ai.trendAdvice.cache.7'), isFalse);
      expect(
        SyncSettingsPolicy.isSyncable(SettingsKeys.localModelTier),
        isFalse,
      );
      expect(SyncSettingsPolicy.isSyncable(SettingsKeys.aiEngine), isFalse);
      expect(
        SyncSettingsPolicy.isSyncable(SettingsKeys.localModelSource),
        isFalse,
      );
      expect(
        SyncSettingsPolicy.isSyncable(SettingsKeys.localModelLoraEnabled),
        isFalse,
      );
      expect(
        SyncSettingsPolicy.isSyncable(SettingsKeys.localModelLoraScale),
        isFalse,
      );
    },
  );

  test('settings conflict resolves by updatedAt instead of canonical text', () {
    const key = SettingsKeys.preferencesAvoid;
    final base = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      settings: [
        makeSetting(
          key: key,
          value: '旧值',
        ).copyWith(updatedAt: Value(DateTime(2026, 1, 1))),
      ],
    );
    final newerLocal = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      settings: [
        makeSetting(
          key: key,
          value: '本地新值',
        ).copyWith(updatedAt: Value(DateTime(2026, 1, 12))),
      ],
    );
    final olderRemote = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      settings: [
        makeSetting(
          key: key,
          value: '远端旧值',
        ).copyWith(updatedAt: Value(DateTime(2026, 1, 11))),
      ],
    );

    final localWins = SyncMerger.merge(
      local: newerLocal,
      remote: olderRemote,
      base: base,
    );
    expect(localWins.payload.settings.single.value, '本地新值');

    final remoteWins = SyncMerger.merge(
      local: olderRemote,
      remote: newerLocal,
      base: base,
    );
    expect(remoteWins.payload.settings.single.value, '本地新值');
  });

  test('legacy settings without updatedAt lose to timestamped edits', () {
    const key = SettingsKeys.preferencesAvoid;
    final base = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      settings: [makeSetting(key: key, value: '旧值')],
    );
    final local = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      settings: [makeSetting(key: key, value: '旧设备值')],
    );
    final remote = payload(
      profiles: [makeProfile()],
      foods: [makeFood()],
      settings: [
        makeSetting(
          key: key,
          value: '新设备值',
        ).copyWith(updatedAt: Value(DateTime(2026, 1, 15))),
      ],
    );

    final result = SyncMerger.merge(local: local, remote: remote, base: base);

    expect(result.payload.settings.single.value, '新设备值');
  });

  test('backup and sync policies share one source of truth', () {
    expect(SettingsPolicy.isBackupable(SettingsKeys.aiModel), isTrue);
    expect(SettingsPolicy.isBackupable(SettingsKeys.remindersEnabled), isTrue);
    expect(SettingsPolicy.isBackupable(SettingsKeys.webdavUrl), isFalse);
    expect(SettingsPolicy.isBackupable(SettingsKeys.aiEngine), isFalse);
    expect(SettingsPolicy.isBackupable(SettingsKeys.aiCopyDate), isFalse);
    expect(SettingsPolicy.isBackupable(SettingsKeys.foodSeedVersion), isFalse);

    for (final key in [
      SettingsKeys.aiModel,
      SettingsKeys.fastingEnabled,
      SettingsKeys.reduceGlass,
      SettingsKeys.remindersEnabled,
      SettingsKeys.aiCopyDate,
      SettingsKeys.foodSeedVersion,
    ]) {
      if (SettingsPolicy.isSyncable(key)) {
        expect(SettingsPolicy.isBackupable(key), isTrue, reason: key);
      }
    }
    expect(SettingsPolicy.isSyncable(SettingsKeys.aiModel), isTrue);
    expect(SettingsPolicy.isSyncable(SettingsKeys.reduceGlass), isFalse);
    expect(SettingsPolicy.isSyncable(SettingsKeys.remindersEnabled), isFalse);
  });
}
