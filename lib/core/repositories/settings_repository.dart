import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db/app_database.dart';
import '../models/models.dart';
import '../providers.dart' show clockProvider, databaseProvider;

final settingsRepositoryProvider = Provider<SettingsRepository>((ref) {
  return SettingsRepository(
    ref.watch(databaseProvider),
    ref.watch(clockProvider),
  );
});

class SettingsRepository {
  SettingsRepository(this._db, this.clock);

  final AppDatabase _db;
  final DateTime Function() clock;

  Future<void> saveFastingPlan(FastingPlan plan) {
    return _db.setSettings({
      SettingsKeys.fastingEnabled: plan.enabled.toString(),
      SettingsKeys.fastingStartHour: plan.startHour.toString(),
      SettingsKeys.fastingEndHour: plan.endHour.toString(),
      SettingsKeys.fastingMealPlan: plan.mealPlan.storageValue,
    });
  }

  Future<void> setDemoHealth(bool enabled) =>
      _db.setSetting(SettingsKeys.demoHealth, enabled.toString());

  Future<void> setNotificationHealthEnabled(bool enabled) => _db.setSetting(
    SettingsKeys.notificationHealthEnabled,
    enabled.toString(),
  );

  Future<void> setReduceGlass(bool enabled) =>
      _db.setSetting(SettingsKeys.reduceGlass, enabled.toString());

  Future<void> markBackupExported() =>
      _db.setSetting(SettingsKeys.lastBackupAt, clock().toIso8601String());

  Future<void> clearAllData() async {
    await _db.clearAllData();
    await _db.seedIfNeeded();
  }
}
