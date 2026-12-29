import '../models/models.dart';

/// Single source of truth for which settings leave the device.
class SettingsPolicy {
  const SettingsPolicy._();

  static const _cachePrefixes = <String>[
    'ai.copy.',
    'ai.targets.',
    'ai.trendAdvice.',
  ];

  static const _deviceLocalPrefixes = <String>['webdav.', 'ai.local.'];

  static const _deviceLocalKeys = <String>{
    SettingsKeys.aiEngine,
    SettingsKeys.strictFoodLibraryMatch,
    SettingsKeys.cloudEnableSearch,
    SettingsKeys.demoHealth,
    SettingsKeys.notificationHealthEnabled,
    SettingsKeys.notificationsEnabled,
    SettingsKeys.healthWeightSyncedAt,
    SettingsKeys.lastBackupAt,
  };

  static const _bookkeepingKeys = <String>{
    SettingsKeys.foodSeedVersion,
    SettingsKeys.foodComboSeedVersion,
  };

  static const _syncExcludedKeys = <String>{
    SettingsKeys.reduceGlass,
    SettingsKeys.foodSeedVersion,
    SettingsKeys.foodComboSeedVersion,
  };

  static bool isCache(String key) => _cachePrefixes.any(key.startsWith);

  static bool isDeviceLocal(String key) =>
      _deviceLocalKeys.contains(key) ||
      _deviceLocalPrefixes.any(key.startsWith);

  static bool isBookkeeping(String key) => _bookkeepingKeys.contains(key);

  static bool isBackupable(String key) =>
      !isCache(key) && !isDeviceLocal(key) && !isBookkeeping(key);

  static bool isSyncable(String key) {
    if (!isBackupable(key)) return false;
    if (key.startsWith('reminders.')) return false;
    return !_syncExcludedKeys.contains(key);
  }

  /// Device settings survive an import; caches and seed bookkeeping are
  /// discarded so they can be rebuilt from the restored data.
  static bool shouldPreserveOnImport(String key) => isDeviceLocal(key);
}

/// Kept as a compatibility facade for callers that only care about sync.
class SyncSettingsPolicy {
  const SyncSettingsPolicy._();

  static bool isSyncable(String key) => SettingsPolicy.isSyncable(key);
}
