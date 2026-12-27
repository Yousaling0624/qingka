import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/backup_codec.dart';
import 'package:qingka/core/services/backup_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late BackupService service;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = BackupService(db);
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
  });

  tearDown(() async {
    await db.close();
  });

  test('export omits WebDAV server settings', () async {
    await db.setSetting(SettingsKeys.webdavUrl, 'https://dav.example.com');
    await db.setSetting(SettingsKeys.webdavUsername, 'alice');
    await db.setSetting(SettingsKeys.webdavEnabled, 'true');
    await db.setSetting(SettingsKeys.aiModel, 'deepseek-chat');
    await db.setSetting(SettingsKeys.aiEngine, 'local');
    await db.setSetting(SettingsKeys.localModelTier, 'lite');
    await db.setSetting(SettingsKeys.localModelSource, 'huggingFace');
    await db.setSetting(SettingsKeys.localModelAccelerator, 'npu');
    await db.setSetting(SettingsKeys.localModelPerformance, 'performance');
    await db.setSetting(SettingsKeys.localModelLoraEnabled, 'false');
    await db.setSetting(SettingsKeys.localModelLoraScale, '0.70');
    await db.setSetting(SettingsKeys.demoHealth, 'true');
    await db.setSetting(SettingsKeys.notificationsEnabled, 'true');
    await db.setSetting(SettingsKeys.aiCopyDate, '2026-01-15');
    await db.setSetting(
      SettingsKeys.foodSeedVersion,
      AppDatabase.currentFoodSeedVersion.toString(),
    );

    final data = await service.exportData();
    final keys = {
      for (final item in data['settings'] as List)
        (item as Map)['key'] as String,
    };

    expect(keys, contains(SettingsKeys.aiModel));
    expect(keys, isNot(contains(SettingsKeys.webdavUrl)));
    expect(keys, isNot(contains(SettingsKeys.webdavUsername)));
    expect(keys, isNot(contains(SettingsKeys.webdavEnabled)));
    expect(keys, isNot(contains(SettingsKeys.aiEngine)));
    expect(keys, isNot(contains(SettingsKeys.localModelTier)));
    expect(keys, isNot(contains(SettingsKeys.localModelSource)));
    expect(keys, isNot(contains(SettingsKeys.localModelAccelerator)));
    expect(keys, isNot(contains(SettingsKeys.localModelPerformance)));
    expect(keys, isNot(contains(SettingsKeys.localModelLoraEnabled)));
    expect(keys, isNot(contains(SettingsKeys.localModelLoraScale)));
    expect(keys, isNot(contains(SettingsKeys.demoHealth)));
    expect(keys, isNot(contains(SettingsKeys.notificationsEnabled)));
    expect(keys, isNot(contains(SettingsKeys.aiCopyDate)));
    expect(keys, isNot(contains(SettingsKeys.foodSeedVersion)));
  });

  test('export stamps exportedAt from the injected clock', () async {
    final fixed = DateTime(2026, 4, 5, 6, 7, 8);
    final clocked = BackupService(db, clock: () => fixed);
    final data = await clocked.exportData();
    expect(data['exportedAt'], fixed.toIso8601String());
  });

  test('import preserves local WebDAV settings', () async {
    await db.setSetting(SettingsKeys.webdavUrl, 'https://dav.example.com');
    await db.setSetting(SettingsKeys.webdavUsername, 'alice');
    await db.setSetting(SettingsKeys.aiModel, 'old-model');
    await db.setSetting(SettingsKeys.aiEngine, 'local');
    await db.setSetting(SettingsKeys.localModelTier, 'lite');
    await db.setSetting(SettingsKeys.localModelSource, 'domestic');
    await db.setSetting(SettingsKeys.localModelAccelerator, 'npu');
    await db.setSetting(SettingsKeys.localModelPerformance, 'balanced');
    await db.setSetting(SettingsKeys.localModelLoraEnabled, 'false');
    await db.setSetting(SettingsKeys.localModelLoraScale, '0.70');

    final backup = await service.exportData();
    // Simulate an older backup that still carried WebDAV keys plus a new AI.
    final settings = (backup['settings'] as List).cast<Map<String, dynamic>>();
    settings.removeWhere((item) => item['key'] == SettingsKeys.aiModel);
    settings.add({'key': SettingsKeys.aiModel, 'value': 'new-model'});
    settings.add({
      'key': SettingsKeys.webdavUrl,
      'value': 'https://evil.example',
    });
    settings.add({'key': 'webdav.username', 'value': 'mallory'});
    settings.add({'key': SettingsKeys.localModelTier, 'value': 'standard'});
    settings.add({'key': SettingsKeys.aiEngine, 'value': 'cloud'});
    settings.add({
      'key': SettingsKeys.localModelSource,
      'value': 'huggingFace',
    });
    settings.add({'key': SettingsKeys.localModelAccelerator, 'value': 'cpu'});
    settings.add({
      'key': SettingsKeys.localModelPerformance,
      'value': 'performance',
    });
    settings.add({'key': SettingsKeys.localModelLoraEnabled, 'value': 'true'});
    settings.add({'key': SettingsKeys.localModelLoraScale, 'value': '1.50'});

    await service.importFromJson(jsonEncode(backup));

    expect(await db.getSetting(SettingsKeys.aiModel), 'new-model');
    expect(await db.getSetting(SettingsKeys.aiEngine), 'local');
    expect(
      await db.getSetting(SettingsKeys.webdavUrl),
      'https://dav.example.com',
    );
    expect(await db.getSetting(SettingsKeys.webdavUsername), 'alice');
    expect(await db.getSetting(SettingsKeys.localModelTier), 'lite');
    expect(await db.getSetting(SettingsKeys.localModelSource), 'domestic');
    expect(await db.getSetting(SettingsKeys.localModelAccelerator), 'npu');
    expect(await db.getSetting(SettingsKeys.localModelPerformance), 'balanced');
    expect(await db.getSetting(SettingsKeys.localModelLoraEnabled), 'false');
    expect(await db.getSetting(SettingsKeys.localModelLoraScale), '0.70');
  });

  test(
    'import restores bundled foods missing from a non-empty old backup',
    () async {
      final restored = {
        'app': BackupCodec.appId,
        'version': 1,
        'profile': [(await db.getProfile())!.toJson()],
        'foods': [
          {
            'id': 'custom-1',
            'name': '我的自制饭',
            'pinyin': '',
            'category': '主食',
            'caloriesPer100g': 150,
            'proteinPer100g': 5,
            'fatPer100g': 3,
            'carbsPer100g': 25,
            'sodiumPer100g': 100,
            'defaultPortionGrams': 150,
            'portionLabel': '1碗',
            'source': 'custom',
            'isCustom': true,
            'createdAt': DateTime(2025, 1, 1).toIso8601String(),
            'updatedAt': DateTime(2025, 1, 1).toIso8601String(),
          },
        ],
      };

      await service.importFromJson(jsonEncode(restored));

      expect(
        await db.getSetting(SettingsKeys.foodSeedVersion),
        AppDatabase.currentFoodSeedVersion.toString(),
      );
      expect(await db.getFoodById('custom-1'), isNotNull);
      final foods = await db.select(db.foods).get();
      expect(foods.length, greaterThan(100));
      expect(foods.any((food) => food.name == '米饭'), isTrue);
    },
  );

  test(
    'restore keeps local photo references without exporting their paths',
    () async {
      await db.addMealEntry(
        MealEntriesCompanion.insert(
          id: 'entry-photo',
          eatenAt: DateTime(2026, 1, 15, 12),
          mealType: 'lunch',
          foodId: const Value('food-1'),
          name: '米饭',
          grams: 150,
          calories: 174,
          proteinG: 3.9,
          fatG: 0.45,
          carbsG: 38.85,
          sodiumMg: 3,
          photoPath: const Value('/private/dish.jpg'),
        ),
      );

      final exported = await service.exportData();
      expect(jsonEncode(exported), isNot(contains('/private/dish.jpg')));

      await service.importFromJson(jsonEncode(exported));

      final restored = await db.select(db.mealEntries).getSingle();
      expect(restored.photoPath, '/private/dish.jpg');
    },
  );
}
