import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/repositories/ai_settings_repository.dart';
import 'package:qingka/core/repositories/settings_repository.dart';
import 'package:qingka/core/services/ai_service.dart';

class _FakeAiService extends AiService {
  final savedEngines = <AiEngine>[];
  final savedConfigs = <AiConfig>[];

  @override
  Future<void> saveEngine(AiEngine engine, AppDatabase db) async {
    savedEngines.add(engine);
  }

  @override
  Future<void> saveConfig(AiConfig config, AppDatabase db) async {
    savedConfigs.add(config);
  }
}

void main() {
  late AppDatabase db;
  late DateTime now;
  late SettingsRepository repository;

  setUp(() {
    now = DateTime(2026, 1, 15, 12, 30);
    db = AppDatabase.forTesting(NativeDatabase.memory(), clock: () => now);
    repository = SettingsRepository(db, () => now);
  });

  tearDown(() => db.close());

  test('fasting plan writes all four settings together', () async {
    await repository.saveFastingPlan(
      const FastingPlan(
        enabled: true,
        startHour: 14,
        mealPlan: FastingMealPlan.twoMeals,
      ),
    );

    expect(await db.getSetting(SettingsKeys.fastingEnabled), 'true');
    expect(await db.getSetting(SettingsKeys.fastingStartHour), '14');
    expect(await db.getSetting(SettingsKeys.fastingEndHour), '22');
    expect(
      await db.getSetting(SettingsKeys.fastingMealPlan),
      FastingMealPlan.twoMeals.storageValue,
    );
  });

  test('health and appearance toggles persist string booleans', () async {
    await repository.setDemoHealth(false);
    await repository.setNotificationHealthEnabled(true);
    await repository.setReduceGlass(true);

    expect(await db.getSetting(SettingsKeys.demoHealth), 'false');
    expect(await db.getSetting(SettingsKeys.notificationHealthEnabled), 'true');
    expect(await db.getSetting(SettingsKeys.reduceGlass), 'true');
  });

  test('backup marker uses injected clock', () async {
    now = DateTime(2026, 2, 3, 4, 5, 6);
    await repository.markBackupExported();
    expect(
      await db.getSetting(SettingsKeys.lastBackupAt),
      now.toIso8601String(),
    );
  });

  test('provider wires repository clock from clockProvider', () async {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => DateTime(2026, 3, 4, 5, 6, 7)),
      ],
    );
    addTearDown(container.dispose);

    await container.read(settingsRepositoryProvider).markBackupExported();
    expect(
      await db.getSetting(SettingsKeys.lastBackupAt),
      DateTime(2026, 3, 4, 5, 6, 7).toIso8601String(),
    );
  });

  test('AI config save forwards service and clears generated caches', () async {
    final ai = _FakeAiService();
    final aiRepository = AiSettingsRepository(db, ai);
    for (final key in const [
      SettingsKeys.aiCopyDate,
      SettingsKeys.aiCopySignature,
      SettingsKeys.aiCopyAttemptSignature,
      SettingsKeys.aiCopyGreeting,
      SettingsKeys.aiCopyTip,
      SettingsKeys.aiTargetsSignature,
      SettingsKeys.aiTargetsCache,
      SettingsKeys.aiTargetsUpdatedAt,
    ]) {
      await db.setSetting(key, 'cached');
    }
    const config = AiConfig(
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
      apiKey: 'key',
      enabled: true,
    );

    await aiRepository.saveEngine(AiEngine.local);
    await aiRepository.saveConfig(config);

    expect(ai.savedEngines, [AiEngine.local]);
    expect(ai.savedConfigs, [config]);
    for (final key in const [
      SettingsKeys.aiCopyDate,
      SettingsKeys.aiCopySignature,
      SettingsKeys.aiCopyAttemptSignature,
      SettingsKeys.aiCopyGreeting,
      SettingsKeys.aiCopyTip,
      SettingsKeys.aiTargetsSignature,
      SettingsKeys.aiTargetsCache,
      SettingsKeys.aiTargetsUpdatedAt,
    ]) {
      expect(await db.getSetting(key), '');
    }
  });
}
