import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/backup_codec.dart';
import 'package:qingka/core/services/backup_service.dart';
import 'package:qingka/core/services/sync_base_store.dart';
import 'package:qingka/core/services/webdav_client.dart';
import 'package:qingka/core/services/webdav_config.dart';
import 'package:qingka/core/services/webdav_sync_service.dart';

class _MemoryBaseStore implements SyncBaseStore {
  String? content;

  @override
  Future<String?> read() async => content;

  @override
  Future<void> write(String content) async => this.content = content;

  @override
  Future<void> clear() async => content = null;
}

class _FakeWebDavClient extends WebDavClient {
  _FakeWebDavClient();

  String? content;
  String? etag;
  final Map<String, String> contentsByKey = {};
  final Map<String, String> etagsByKey = {};
  int _etagCounter = 0;
  int conflictsToThrow = 0;
  int uploads = 0;
  int downloads = 0;
  Future<void> Function()? onDownload;

  @override
  Future<WebDavRemoteFile?> download(WebDavConfig config) async {
    downloads++;
    await onDownload?.call();
    final keyed = contentsByKey[config.remoteKey];
    if (keyed != null) {
      return WebDavRemoteFile(
        content: keyed,
        etag: etagsByKey[config.remoteKey],
      );
    }
    if (content == null) return null;
    return WebDavRemoteFile(content: content!, etag: etag);
  }

  @override
  Future<String?> upload(
    WebDavConfig config,
    String content, {
    String? etag,
  }) async {
    uploads++;
    if (conflictsToThrow > 0) {
      conflictsToThrow--;
      throw WebDavConflictException();
    }
    final currentEtag = etagsByKey[config.remoteKey] ?? this.etag;
    if (currentEtag != null && etag != currentEtag) {
      throw WebDavConflictException();
    }
    final nextEtag = 'etag-${++_etagCounter}';
    if (contentsByKey.containsKey(config.remoteKey)) {
      contentsByKey[config.remoteKey] = content;
      etagsByKey[config.remoteKey] = nextEtag;
    } else {
      this.content = content;
      this.etag = nextEtag;
    }
    return nextEtag;
  }

  @override
  Future<void> ensureDirectory(WebDavConfig config) async {}
}

const _config = WebDavConfig(
  baseUrl: 'https://dav.example.com/dav',
  username: 'u',
  password: 'p',
  remotePath: 'qingka',
);

Future<AppDatabase> _newDb() async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  await db.saveProfile(
    ProfilesCompanion.insert(
      sex: 'male',
      birthYear: 1996,
      heightCm: 175,
      weightKg: 75,
      goalWeightKg: 65,
      activityLevel: 'moderate',
      weeklyRateKg: -0.5,
      onboardingDone: const Value(true),
    ),
  );
  await db.addCustomFood(
    FoodsCompanion.insert(
      id: 'food-1',
      name: '米饭',
      category: '主食',
      caloriesPer100g: 116,
      proteinPer100g: 2.6,
      fatPer100g: 0.3,
      carbsPer100g: 25.9,
      sodiumPer100g: 2,
    ),
  );
  await db.setSettings({
    SettingsKeys.foodSeedVersion: AppDatabase.currentFoodSeedVersion.toString(),
    SettingsKeys.foodComboSeedVersion: AppDatabase.currentComboSeedVersion
        .toString(),
  });
  return db;
}

MealEntriesCompanion _entry(
  String id, {
  String name = '米饭',
  double grams = 150,
}) {
  return MealEntriesCompanion.insert(
    id: id,
    eatenAt: DateTime(2026, 1, 15, 12, 30),
    mealType: 'lunch',
    name: name,
    grams: grams,
    calories: 174,
    proteinG: 3.9,
    fatG: 0.45,
    carbsG: 38.85,
    sodiumMg: 3,
    foodId: const Value('food-1'),
  );
}

void main() {
  late AppDatabase dbA;
  late AppDatabase dbB;
  late _FakeWebDavClient client;
  late _MemoryBaseStore baseA;
  late _MemoryBaseStore baseB;
  late WebDavSyncService syncA;
  late WebDavSyncService syncB;

  setUp(() async {
    dbA = await _newDb();
    dbB = await _newDb();
    client = _FakeWebDavClient();
    baseA = _MemoryBaseStore();
    baseB = _MemoryBaseStore();
    var tick = 0;
    DateTime clock() => DateTime(2026, 2, 1, 10, 0, tick++);
    syncA = WebDavSyncService(
      db: dbA,
      backup: BackupService(dbA),
      client: client,
      baseStore: baseA,
      clock: clock,
    );
    syncB = WebDavSyncService(
      db: dbB,
      backup: BackupService(dbB),
      client: client,
      baseStore: baseB,
      clock: clock,
    );
  });

  tearDown(() async {
    await dbA.close();
    await dbB.close();
  });

  test('first sync uploads local data and writes the base snapshot', () async {
    await dbA.addMealEntry(_entry('e1'));

    final outcome = await syncA.sync(_config);

    expect(outcome.changedRemote, isTrue);
    expect(outcome.changedLocal, isFalse);
    expect(outcome.nothingToSync, isFalse);
    expect(client.content, isNotNull);
    final remote = BackupCodec.decode(client.content!);
    expect(remote.entries.map((e) => e.id), ['e1']);
    expect(remote.profiles, hasLength(1));
    expect(baseA.content, isNotNull);
    final lastSync = await dbA.getSetting(SettingsKeys.webdavLastSyncAt);
    expect(lastSync, isNotNull);
  });

  test('two devices exchange additions and deletions', () async {
    await dbA.addMealEntry(_entry('e1'));
    await syncA.sync(_config);

    // Device B pulls A's entry.
    var outcome = await syncB.sync(_config);
    expect(outcome.changedLocal, isTrue);
    expect(outcome.changedRemote, isFalse);
    expect((await dbB.select(dbB.mealEntries).get()).map((e) => e.id), ['e1']);

    // B adds an entry, A pulls it.
    await dbB.addMealEntry(_entry('e2', name: '鸡蛋'));
    outcome = await syncB.sync(_config);
    expect(outcome.changedRemote, isTrue);
    outcome = await syncA.sync(_config);
    expect(outcome.changedLocal, isTrue);
    expect((await dbA.select(dbA.mealEntries).get()).map((e) => e.id).toSet(), {
      'e1',
      'e2',
    });

    // A deletes e1, B sees the deletion.
    await dbA.deleteMealEntry('e1');
    await syncA.sync(_config);
    outcome = await syncB.sync(_config);
    expect(outcome.changedLocal, isTrue);
    expect((await dbB.select(dbB.mealEntries).get()).map((e) => e.id), ['e2']);
  });

  test(
    'device-local settings stay local and syncable settings propagate',
    () async {
      await dbA.setSetting(SettingsKeys.preferencesAvoid, '香菜');
      await dbA.setSetting(SettingsKeys.reduceGlass, 'true');
      await dbA.setSetting(SettingsKeys.webdavUrl, _config.baseUrl);
      await dbA.setSetting(SettingsKeys.remindersEnabled, 'true');
      await dbB.setSetting(SettingsKeys.reduceGlass, 'false');
      await dbB.setSetting(SettingsKeys.demoHealth, 'true');
      await dbB.setSetting(SettingsKeys.webdavUrl, _config.baseUrl);

      await syncA.sync(_config);
      final remoteJson = jsonDecode(client.content!) as Map<String, dynamic>;
      final remoteSettings = {
        for (final item in remoteJson['settings'] as List)
          (item as Map)['key'] as String: item['value'],
      };
      expect(remoteSettings[SettingsKeys.preferencesAvoid], '香菜');
      expect(remoteSettings.containsKey(SettingsKeys.reduceGlass), isFalse);
      expect(
        remoteSettings.containsKey(SettingsKeys.remindersEnabled),
        isFalse,
      );
      expect(remoteSettings.containsKey(SettingsKeys.webdavUrl), isFalse);

      await syncB.sync(_config);
      expect(await dbB.getSetting(SettingsKeys.preferencesAvoid), '香菜');
      expect(await dbB.getSetting(SettingsKeys.reduceGlass), 'false');
      expect(await dbB.getSetting(SettingsKeys.demoHealth), 'true');
      expect(await dbB.getSetting(SettingsKeys.webdavUrl), _config.baseUrl);
    },
  );

  test('retries the merge when the remote file changes during upload', () async {
    await dbA.addMealEntry(_entry('e1'));
    await syncA.sync(_config);

    // Another device changes the remote file and then A's first PUT conflicts.
    final remoteDoc = BackupCodec.decode(client.content!);
    await dbB.addMealEntry(_entry('e-from-b'));
    final bPayload = await BackupService(dbB).loadPayload();
    client.content = jsonEncode(
      BackupCodec.encodePayload(
        remoteDoc.copyWith(
          entries: [...remoteDoc.entries, ...bPayload.entries],
          foods: [...remoteDoc.foods, ...bPayload.foods],
        ),
      ),
    );
    client.etag = 'etag-b';
    client.conflictsToThrow = 1;

    await dbA.addMealEntry(_entry('e-from-a'));
    final outcome = await syncA.sync(_config);

    expect(outcome.changedRemote, isTrue);
    expect(client.uploads, 3);
    expect(client.downloads, 3);
    final finalRemote = BackupCodec.decode(client.content!);
    expect(finalRemote.entries.map((e) => e.id).toSet(), {
      'e1',
      'e-from-b',
      'e-from-a',
    });
  });

  test('skips upload when local data already matches remote', () async {
    await dbA.addMealEntry(_entry('e1'));
    await syncA.sync(_config);
    final uploadsAfterFirst = client.uploads;

    final outcome = await syncA.sync(_config);

    expect(outcome.changedLocal, isFalse);
    expect(outcome.changedRemote, isFalse);
    expect(client.uploads, uploadsAfterFirst);
  });

  test('nothing is uploaded before onboarding has a profile', () async {
    final emptyDb = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(emptyDb.close);
    final service = WebDavSyncService(
      db: emptyDb,
      backup: BackupService(emptyDb),
      client: client,
      baseStore: _MemoryBaseStore(),
    );

    final outcome = await service.sync(_config);

    expect(outcome.nothingToSync, isTrue);
    expect(client.content, isNull);
    expect(client.uploads, 0);
  });

  test('remote file can be decoded as a manual backup', () async {
    await dbA.addMealEntry(_entry('e1'));
    await syncA.sync(_config);
    final decoded = BackupCodec.decode(client.content!);
    expect(decoded.profiles.single.sex, 'male');
    expect(decoded.entries.single.name, '米饭');
  });

  test('a changed remote key ignores the old base snapshot', () async {
    await dbA.addMealEntry(_entry('e1'));
    await syncA.sync(_config);

    final other = _config.copyWith(remotePath: 'another');
    // The new remote still holds e1; the local deletion must NOT be treated as
    // a pending deletion against this unrelated remote folder.
    client.contentsByKey[other.remoteKey] = client.content!;
    client.etagsByKey[other.remoteKey] = 'other-etag';
    await dbA.deleteMealEntry('e1');

    final outcome = await syncA.sync(other);

    expect(outcome.changedRemote, isFalse);
    expect(outcome.changedLocal, isTrue);
    expect((await dbA.select(dbA.mealEntries).get()).map((e) => e.id), ['e1']);
  });

  test('local writes during a sync are not overwritten', () async {
    await dbA.addMealEntry(_entry('e1'));
    await syncA.sync(_config);

    // Another device adds an entry to the remote file.
    final remoteDoc = BackupCodec.decode(client.content!);
    await dbB.addMealEntry(_entry('e-from-b'));
    final bPayload = await BackupService(dbB).loadPayload();
    client.content = jsonEncode(
      BackupCodec.encodePayload(
        remoteDoc.copyWith(
          entries: [...remoteDoc.entries, ...bPayload.entries],
          foods: [...remoteDoc.foods, ...bPayload.foods],
        ),
      ),
    );
    client.etag = 'etag-b';

    await dbA.addMealEntry(_entry('e-from-a'));
    var injected = false;
    client.onDownload = () async {
      if (injected) return;
      injected = true;
      await dbA.addMealEntry(_entry('e-during-sync'));
    };

    final outcome = await syncA.sync(_config);

    expect(outcome.changedLocal, isTrue);
    expect((await dbA.select(dbA.mealEntries).get()).map((e) => e.id).toSet(), {
      'e1',
      'e-from-a',
      'e-from-b',
      'e-during-sync',
    });
    final remote = BackupCodec.decode(client.content!);
    expect(remote.entries.map((e) => e.id).toSet(), {
      'e1',
      'e-from-a',
      'e-from-b',
      'e-during-sync',
    });
  });
}
