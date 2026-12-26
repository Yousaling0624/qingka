import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import '../db/app_database.dart';
import 'backup_codec.dart';
import 'settings_policy.dart';

export 'settings_policy.dart';

class SyncMergeResult {
  const SyncMergeResult({
    required this.payload,
    required this.changedLocal,
    required this.changedRemote,
  });

  final BackupPayload payload;

  /// True when applying the merged payload changes local data.
  final bool changedLocal;

  /// True when the merged payload differs from the remote snapshot.
  final bool changedRemote;
}

class _Row<T> {
  const _Row({
    required this.key,
    required this.canonical,
    required this.timestamp,
    required this.row,
  });

  final String key;
  final String canonical;
  final DateTime? timestamp;
  final T row;
}

/// Three-way merge of local, remote and last-synced (base) payloads.
///
/// Rows are matched by a stable key per table; deletions propagate when only
/// one side changed, and conflicting edits resolve by the newest timestamp
/// with a deterministic canonical tie-break so every device converges.
class SyncMerger {
  const SyncMerger._();

  static SyncMergeResult merge({
    required BackupPayload local,
    required BackupPayload? remote,
    required BackupPayload? base,
  }) {
    const empty = BackupPayload(
      profiles: [],
      targets: [],
      foods: [],
      entries: [],
      weights: [],
      health: [],
      settings: [],
      fasting: [],
    );
    final normalizedLocal = _normalizeBundledFoodIds(local);
    final remoteRows = _normalizeBundledFoodIds(remote ?? empty);
    final baseRows = _normalizeBundledFoodIds(base ?? empty);

    // ---- foods (bundled rows use deterministic ids; user rows use their uuid)
    final localFoods = _index(normalizedLocal.foods, _foodRow);
    final remoteFoods = _index(remoteRows.foods, _foodRow);
    final baseFoods = _index(baseRows.foods, _foodRow);
    final pickedFoodRows = _mergeTable(localFoods, remoteFoods, baseFoods);
    final mergedFoods = pickedFoodRows.values.map((row) => row.row).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final mergedFoodRows = _index(mergedFoods, _foodRow);

    // ---- meal entries ----
    final localEntries = _index(normalizedLocal.entries, _entryRow);
    final remoteEntries = _index(remoteRows.entries, _entryRow);
    final baseEntries = _index(baseRows.entries, _entryRow);
    final mergedEntryRows = _mergeTable(
      localEntries,
      remoteEntries,
      baseEntries,
    );
    final mergedEntries = mergedEntryRows.values.map((row) => row.row).toList();
    mergedEntries.sort((a, b) => a.id.compareTo(b.id));
    final finalEntryRows = _index(mergedEntries, _entryRow);

    // ---- profile ----
    final localProfile = _index(normalizedLocal.profiles, _profileRow);
    final remoteProfile = _index(remoteRows.profiles, _profileRow);
    final baseProfile = _index(baseRows.profiles, _profileRow);
    final mergedProfiles = _mergeTable(
      localProfile,
      remoteProfile,
      baseProfile,
    ).values.map((row) => row.row).toList();

    // ---- targets (natural key: effectiveFrom) ----
    final localTargets = _index(normalizedLocal.targets, _targetRow);
    final remoteTargets = _index(remoteRows.targets, _targetRow);
    final baseTargets = _index(baseRows.targets, _targetRow);
    final mergedTargetRows =
        _mergeTable(
          localTargets,
          remoteTargets,
          baseTargets,
        ).values.map((row) => row.row).toList()..sort((a, b) {
          final byTime = a.effectiveFrom.compareTo(b.effectiveFrom);
          if (byTime != 0) return byTime;
          return _canonicalJson(a.toJson())
              .compareTo(_canonicalJson(b.toJson()));
        });
    // Target ids are local auto-increment values; renumber deterministically
    // so rows from different devices never collide on insert.
    final mergedTargets = [
      for (var i = 0; i < mergedTargetRows.length; i++)
        mergedTargetRows[i].copyWith(id: i + 1),
    ];

    // ---- weight logs ----
    final mergedWeights =
        _mergeTable(
            _index(normalizedLocal.weights, _weightRow),
            _index(remoteRows.weights, _weightRow),
            _index(baseRows.weights, _weightRow),
          ).values.map((row) => row.row).toList()
          ..sort((a, b) => a.id.compareTo(b.id));

    // ---- health samples (keyed by local calendar day) ----
    final mergedHealth =
        _mergeTable(
            _index(normalizedLocal.health, _healthRow),
            _index(remoteRows.health, _healthRow),
            _index(baseRows.health, _healthRow),
          ).values.map((row) => row.row).toList()
          ..sort((a, b) => a.day.compareTo(b.day));

    // ---- settings ----
    final localSettings = _index(
      normalizedLocal.settings.where(
        (row) => SyncSettingsPolicy.isSyncable(row.key),
      ),
      _settingRow,
    );
    final remoteSettings = _index(
      remoteRows.settings.where(
        (row) => SyncSettingsPolicy.isSyncable(row.key),
      ),
      _settingRow,
    );
    final baseSettings = _index(
      baseRows.settings.where((row) => SyncSettingsPolicy.isSyncable(row.key)),
      _settingRow,
    );
    final mergedSettings =
        _mergeTable(
            localSettings,
            remoteSettings,
            baseSettings,
          ).values.map((row) => row.row).toList()
          ..sort((a, b) => a.key.compareTo(b.key));

    // ---- fasting sessions ----
    final mergedFasting =
        _mergeTable(
            _index(normalizedLocal.fasting, _fastingRow),
            _index(remoteRows.fasting, _fastingRow),
            _index(baseRows.fasting, _fastingRow),
          ).values.map((row) => row.row).toList()
          ..sort((a, b) => a.id.compareTo(b.id));

    // ---- goal milestones (deterministic ids) ----
    final mergedMilestones =
        _mergeTable(
            _index(normalizedLocal.goalMilestones, _milestoneRow),
            _index(remoteRows.goalMilestones, _milestoneRow),
            _index(baseRows.goalMilestones, _milestoneRow),
          ).values.map((row) => row.row).toList()
          ..sort((a, b) => a.id.compareTo(b.id));

    // ---- weight plans ----
    final mergedPlans =
        _mergeTable(
            _index(normalizedLocal.weightPlans, _planRow),
            _index(remoteRows.weightPlans, _planRow),
            _index(baseRows.weightPlans, _planRow),
          ).values.map((row) => row.row).toList()
          ..sort((a, b) => a.id.compareTo(b.id));

    final merged = BackupPayload(
      profiles: mergedProfiles,
      targets: mergedTargets,
      foods: mergedFoods,
      entries: mergedEntries,
      weights: mergedWeights,
      health: mergedHealth,
      settings: mergedSettings,
      fasting: mergedFasting,
      goalMilestones: mergedMilestones,
      weightPlans: mergedPlans,
    );

    final changedLocal =
        _countDiff(mergedFoodRows, localFoods) +
            _countDiff(finalEntryRows, localEntries) +
            _countDiff(_index(mergedProfiles, _profileRow), localProfile) +
            _countDiff(_index(mergedTargets, _targetRow), localTargets) +
            _countDiff(
              _index(mergedWeights, _weightRow),
              _index(normalizedLocal.weights, _weightRow),
            ) +
            _countDiff(
              _index(mergedHealth, _healthRow),
              _index(normalizedLocal.health, _healthRow),
            ) +
            _countDiff(_index(mergedSettings, _settingRow), localSettings) +
            _countDiff(
              _index(mergedFasting, _fastingRow),
              _index(normalizedLocal.fasting, _fastingRow),
            ) +
            _countDiff(
              _index(mergedMilestones, _milestoneRow),
              _index(normalizedLocal.goalMilestones, _milestoneRow),
            ) +
            _countDiff(
              _index(mergedPlans, _planRow),
              _index(normalizedLocal.weightPlans, _planRow),
            ) >
        0;

    final changedRemote =
        _countDiff(mergedFoodRows, remoteFoods) +
            _countDiff(finalEntryRows, remoteEntries) +
            _countDiff(_index(mergedProfiles, _profileRow), remoteProfile) +
            _countDiff(_index(mergedTargets, _targetRow), remoteTargets) +
            _countDiff(
              _index(mergedWeights, _weightRow),
              _index(remoteRows.weights, _weightRow),
            ) +
            _countDiff(
              _index(mergedHealth, _healthRow),
              _index(remoteRows.health, _healthRow),
            ) +
            _countDiff(_index(mergedSettings, _settingRow), remoteSettings) +
            _countDiff(
              _index(mergedFasting, _fastingRow),
              _index(remoteRows.fasting, _fastingRow),
            ) +
            _countDiff(
              _index(mergedMilestones, _milestoneRow),
              _index(remoteRows.goalMilestones, _milestoneRow),
            ) +
            _countDiff(
              _index(mergedPlans, _planRow),
              _index(remoteRows.weightPlans, _planRow),
            ) >
        0;

    return SyncMergeResult(
      payload: merged,
      changedLocal: changedLocal,
      changedRemote: changedRemote,
    );
  }

  /// Returns true when two payloads carry the same syncable data.
  static bool payloadsEqual(BackupPayload a, BackupPayload b) {
    a = _normalizeBundledFoodIds(a);
    b = _normalizeBundledFoodIds(b);
    if (_countDiff(_index(a.foods, _foodRow), _index(b.foods, _foodRow)) > 0) {
      return false;
    }
    if (_countDiff(_index(a.entries, _entryRow), _index(b.entries, _entryRow)) >
        0) {
      return false;
    }
    if (_countDiff(
          _index(a.profiles, _profileRow),
          _index(b.profiles, _profileRow),
        ) >
        0) {
      return false;
    }
    if (_countDiff(
          _index(a.targets, _targetRow),
          _index(b.targets, _targetRow),
        ) >
        0) {
      return false;
    }
    if (_countDiff(
          _index(a.weights, _weightRow),
          _index(b.weights, _weightRow),
        ) >
        0) {
      return false;
    }
    if (_countDiff(_index(a.health, _healthRow), _index(b.health, _healthRow)) >
        0) {
      return false;
    }
    final settingsA = _index(
      a.settings.where((row) => SyncSettingsPolicy.isSyncable(row.key)),
      _settingRow,
    );
    final settingsB = _index(
      b.settings.where((row) => SyncSettingsPolicy.isSyncable(row.key)),
      _settingRow,
    );
    if (_countDiff(settingsA, settingsB) > 0) return false;
    if (_countDiff(
          _index(a.fasting, _fastingRow),
          _index(b.fasting, _fastingRow),
        ) >
        0) {
      return false;
    }
    if (_countDiff(
          _index(a.goalMilestones, _milestoneRow),
          _index(b.goalMilestones, _milestoneRow),
        ) >
        0) {
      return false;
    }
    if (_countDiff(
          _index(a.weightPlans, _planRow),
          _index(b.weightPlans, _planRow),
        ) >
        0) {
      return false;
    }
    return true;
  }

  static BackupPayload _normalizeBundledFoodIds(BackupPayload payload) {
    final remap = <String, String>{};
    final foods = <Food>[];
    for (final food in payload.foods) {
      final stableId = AppDatabase.stableFoodId(food);
      if (stableId != food.id) remap[food.id] = stableId;
      foods.add(stableId == food.id ? food : food.copyWith(id: stableId));
    }
    if (remap.isEmpty) return payload;
    final entries = [
      for (final entry in payload.entries)
        if (entry.foodId != null && remap.containsKey(entry.foodId))
          entry.copyWith(foodId: Value(remap[entry.foodId]))
        else
          entry,
    ];
    return payload.copyWith(foods: foods, entries: entries);
  }

  static Map<String, _Row<T>> _index<T>(
    Iterable<T> rows,
    _Row<T> Function(T row) build,
  ) {
    final result = <String, _Row<T>>{};
    for (final row in rows) {
      final entry = build(row);
      final previous = result[entry.key];
      result[entry.key] = previous == null ? entry : _newer(previous, entry);
    }
    return result;
  }

  static Map<String, _Row<T>> _mergeTable<T>(
    Map<String, _Row<T>> local,
    Map<String, _Row<T>> remote,
    Map<String, _Row<T>> base,
  ) {
    final keys = <String>{...local.keys, ...remote.keys, ...base.keys};
    final merged = <String, _Row<T>>{};
    for (final key in keys) {
      final picked = _pick(local[key], remote[key], base[key]);
      if (picked != null) merged[key] = picked;
    }
    return merged;
  }

  static _Row<T>? _pick<T>(_Row<T>? local, _Row<T>? remote, _Row<T>? base) {
    if (local == null && remote == null) return null;
    if (base == null) {
      if (local == null) return remote;
      if (remote == null) return local;
      if (local.canonical == remote.canonical) return local;
      return _newer(local, remote);
    }
    final localChanged = local?.canonical != base.canonical;
    final remoteChanged = remote?.canonical != base.canonical;
    if (!localChanged && !remoteChanged) return local ?? remote;
    if (localChanged && !remoteChanged) return local;
    if (!localChanged && remoteChanged) return remote;
    // Both sides changed. A deletion on one side yields to a concurrent edit on
    // the other so data is not silently lost.
    if (local == null) return remote;
    if (remote == null) return local;
    if (local.canonical == remote.canonical) return local;
    return _newer(local, remote);
  }

  static _Row<T> _newer<T>(_Row<T> local, _Row<T> remote) {
    final localTime = local.timestamp;
    final remoteTime = remote.timestamp;
    if (localTime != null && remoteTime != null && localTime != remoteTime) {
      return localTime.isAfter(remoteTime) ? local : remote;
    }
    if (localTime != null && remoteTime == null) return local;
    if (localTime == null && remoteTime != null) return remote;
    return local.canonical.compareTo(remote.canonical) >= 0 ? local : remote;
  }

  static int _countDiff<T>(
    Map<String, _Row<T>> merged,
    Map<String, _Row<T>> other,
  ) {
    final keys = <String>{...merged.keys, ...other.keys};
    var count = 0;
    for (final key in keys) {
      final a = merged[key]?.canonical;
      final b = other[key]?.canonical;
      if (a != b) count++;
    }
    return count;
  }

  static _Row<Profile> _profileRow(Profile row) {
    final json = row.toJson()..remove('id');
    return _Row(
      key: 'profile',
      canonical: _canonicalJson(json),
      timestamp: row.updatedAt,
      row: row,
    );
  }

  static _Row<Target> _targetRow(Target row) {
    final json = row.toJson()..remove('id');
    return _Row(
      key: row.effectiveFrom.millisecondsSinceEpoch.toString(),
      canonical: _canonicalJson(json),
      timestamp: row.updatedAt,
      row: row,
    );
  }

  static _Row<Food> _foodRow(Food row) {
    final json = row.toJson()..remove('id');
    return _Row(
      key: AppDatabase.foodIdentity(row),
      canonical: _canonicalJson(json),
      timestamp: row.updatedAt,
      row: row,
    );
  }

  static _Row<MealEntry> _entryRow(MealEntry row) {
    final json = row.toJson()..remove('photoPath');
    return _Row(
      key: row.id,
      canonical: _canonicalJson(json),
      timestamp: row.updatedAt,
      row: row,
    );
  }

  static _Row<WeightLog> _weightRow(WeightLog row) {
    return _Row(
      key: row.id,
      canonical: _canonicalJson(row.toJson()),
      timestamp: row.createdAt,
      row: row,
    );
  }

  static _Row<HealthSample> _healthRow(HealthSample row) {
    final day = row.day;
    final key =
        '${day.year.toString().padLeft(4, '0')}-'
        '${day.month.toString().padLeft(2, '0')}-'
        '${day.day.toString().padLeft(2, '0')}';
    return _Row(
      key: key,
      canonical: _canonicalJson(row.toJson()),
      timestamp: row.updatedAt,
      row: row,
    );
  }

  static _Row<AppSetting> _settingRow(AppSetting row) {
    final json = row.toJson()..remove('updatedAt');
    return _Row(
      key: row.key,
      canonical: _canonicalJson(json),
      timestamp: row.updatedAt,
      row: row,
    );
  }

  static _Row<FastingSession> _fastingRow(FastingSession row) {
    return _Row(
      key: row.id,
      canonical: _canonicalJson(row.toJson()),
      timestamp: row.endAt ?? row.startAt,
      row: row,
    );
  }

  static _Row<GoalMilestone> _milestoneRow(GoalMilestone row) {
    return _Row(
      key: row.id,
      canonical: _canonicalJson(row.toJson()),
      timestamp: row.achievedAt,
      row: row,
    );
  }

  static _Row<WeightPlan> _planRow(WeightPlan row) {
    return _Row(
      key: row.id,
      canonical: _canonicalJson(row.toJson()),
      timestamp: row.updatedAt,
      row: row,
    );
  }

  static String _canonicalJson(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      final entries = keys.map(
        (key) => '${jsonEncode(key)}:${_canonicalJson(value[key])}',
      );
      return '{${entries.join(',')}}';
    }
    if (value is List) {
      return '[${value.map(_canonicalJson).join(',')}]';
    }
    return jsonEncode(value);
  }
}
