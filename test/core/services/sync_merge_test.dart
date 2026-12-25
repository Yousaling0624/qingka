import 'package:flutter_test/flutter_test.dart';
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

  test('same-name foods from different devices dedupe and remap entries', () {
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

    expect(result.payload.foods, hasLength(1));
    expect(result.payload.foods.single.id, 'food-remote');
    expect(result.payload.entries.map((entry) => entry.foodId).toSet(), {
      'food-remote',
    });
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
}
