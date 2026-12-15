import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:health/health.dart';

import '../db/app_database.dart';
import '../models/models.dart';
import '../utils/dates.dart';
import '../utils/nutrition.dart';
import 'notification_health_service.dart';

/// Thin seam over the `health` plugin so permission and availability branches
/// can be exercised without the platform channel.
abstract class HealthAdapter {
  Future<void> configure();

  Future<HealthConnectSdkStatus?> status();

  Future<bool?> hasPermissions(
    List<HealthDataType> types, {
    List<HealthDataAccess>? permissions,
  });

  Future<bool> requestAuthorization(
    List<HealthDataType> types, {
    List<HealthDataAccess>? permissions,
  });

  Future<void> installHealthConnect();

  Future<List<HealthDataPoint>> readPoints({
    required DateTime start,
    required DateTime end,
    required List<HealthDataType> types,
  });
}

class PluginHealthAdapter implements HealthAdapter {
  PluginHealthAdapter([Health? health]) : _health = health ?? Health();

  final Health _health;
  bool _configured = false;

  @override
  Future<void> configure() async {
    if (_configured) return;
    await _health.configure();
    _configured = true;
  }

  @override
  Future<HealthConnectSdkStatus?> status() =>
      _health.getHealthConnectSdkStatus();

  @override
  Future<bool?> hasPermissions(
    List<HealthDataType> types, {
    List<HealthDataAccess>? permissions,
  }) => _health.hasPermissions(types, permissions: permissions);

  @override
  Future<bool> requestAuthorization(
    List<HealthDataType> types, {
    List<HealthDataAccess>? permissions,
  }) => _health.requestAuthorization(types, permissions: permissions);

  @override
  Future<void> installHealthConnect() => _health.installHealthConnect();

  @override
  Future<List<HealthDataPoint>> readPoints({
    required DateTime start,
    required DateTime end,
    required List<HealthDataType> types,
  }) => _health.getHealthDataFromTypes(
    startTime: start,
    endTime: end,
    types: types,
  );
}

/// Maps the SDK availability plus per-type permission results to the state the
/// settings page shows. Kept top-level and pure so every branch is unit tested.
HealthAccessState resolveHealthAccess({
  required HealthConnectSdkStatus sdkStatus,
  required bool stepsGranted,
  required bool activeCaloriesGranted,
  required bool hasData,
}) {
  switch (sdkStatus) {
    case HealthConnectSdkStatus.sdkUnavailable:
      return HealthAccessState.unavailable;
    case HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired:
      return HealthAccessState.needsInstallOrUpdate;
    case HealthConnectSdkStatus.sdkAvailable:
      if (!stepsGranted && !activeCaloriesGranted) {
        return HealthAccessState.unauthorized;
      }
      return hasData
          ? HealthAccessState.authorized
          : HealthAccessState.authorizedNoData;
  }
}

/// Picks the summary the home page should show.
///
/// Health Connect stays authoritative whenever it is authorized and has data;
/// notifications only fill the gap when Health Connect is unavailable,
/// unauthorized, failed, or has no samples for today. Kept pure for tests.
HealthSummary selectHealthSummary({
  required HealthSummary healthConnect,
  HealthSummary? notification,
}) {
  if (notification == null) return healthConnect;
  if (healthConnect.authorized && healthConnect.hasData) return healthConnect;
  return notification;
}

/// Average active calories over the complete days before [today], up to seven
/// days.
///
/// Today's sample is a partial-day cumulative value, so including it would
/// make a morning reading (for example 52 kcal after 900 steps) look like a
/// full-day activity level and collapse TDEE onto BMR in the target plan.
/// Fewer than seven days still use the average of the complete days that are
/// available; only when no complete day exists (the first day) does this
/// return 0, and callers fall back to the profile activity level.
double averageCompletedDayActiveCalories({
  required Iterable<HealthSample> samples,
  required DateTime today,
}) {
  final todayStart = startOfDay(today);
  final windowStart = todayStart.subtract(const Duration(days: 7));
  final values = samples
      .where(
        (sample) =>
            !sample.day.isBefore(windowStart) &&
            sample.day.isBefore(todayStart) &&
            sample.activeCalories > 0,
      )
      .map((sample) => sample.activeCalories)
      .toList();
  if (values.isEmpty) return 0;
  return NutritionMath.average(values);
}

class HealthService {
  HealthService(
    this.db, {
    HealthAdapter? adapter,
    NotificationHealthService? notificationHealth,
  }) : _adapter = adapter ?? PluginHealthAdapter(),
       _notificationHealth = notificationHealth ?? NotificationHealthService();

  final AppDatabase db;
  final HealthAdapter _adapter;
  final NotificationHealthService _notificationHealth;

  static const _stepsType = HealthDataType.STEPS;
  static const _activeCaloriesType = HealthDataType.ACTIVE_ENERGY_BURNED;
  static const _basalCaloriesType = HealthDataType.BASAL_ENERGY_BURNED;
  static const _weightType = HealthDataType.WEIGHT;

  Future<HealthSummary> fetchToday({bool demo = false}) async {
    final today = startOfDay(DateTime.now());
    if (demo) {
      final summary = _demoSummary();
      // 演示数据也落库，趋势页与首页用同一份数字。
      await db.upsertHealthSample(
        HealthSamplesCompanion.insert(
          day: today,
          source: 'demo',
          activeCalories: Value(summary.activeCalories),
          totalCalories: Value(summary.activeCalories),
          steps: Value(summary.steps),
        ),
      );
      return summary;
    }

    final healthConnect = await fetchHealthConnectStatus();
    if (healthConnect.authorized && healthConnect.hasData) {
      return healthConnect;
    }
    final notification = await _notificationFallback();
    var selected = selectHealthSummary(
      healthConnect: healthConnect,
      notification: notification,
    );
    // Health Connect can provide a measured BMR even when today's steps and
    // active calories come from a notification.
    if (selected.fromNotification) {
      selected = selected.withBasalFrom(healthConnect);
    }
    if (selected.fromNotification) {
      await _storeNotificationSample(today, selected);
    }
    return selected;
  }

  /// Health Connect only, without the notification fallback. The settings page
  /// shows this under the Health Connect card so the two sources stay legible.
  Future<HealthSummary> fetchHealthConnectStatus() async {
    final today = startOfDay(DateTime.now());
    try {
      await _adapter.configure();
      final sdkStatus =
          await _adapter.status() ?? HealthConnectSdkStatus.sdkUnavailable;
      if (sdkStatus != HealthConnectSdkStatus.sdkAvailable) {
        return _sdkSummary(sdkStatus);
      }

      // Ask per type because Health Connect returns true only when every type
      // in one call is granted; partial grants are common and allowed here.
      final stepsGranted = await _hasPermission(_stepsType);
      final activeCaloriesGranted = await _hasPermission(_activeCaloriesType);
      final basalGranted = await _hasPermission(_basalCaloriesType);
      final weightGranted = await _hasPermission(_weightType);
      if (!stepsGranted && !activeCaloriesGranted) {
        return HealthSummary.empty(
          access: HealthAccessState.unauthorized,
          message: '尚未授权健康数据，点「去授权」读取步数、活动热量、基础代谢与体重',
        );
      }
      return await _readToday(
        sdkStatus: sdkStatus,
        stepsGranted: stepsGranted,
        activeCaloriesGranted: activeCaloriesGranted,
        basalGranted: basalGranted,
        weightGranted: weightGranted,
      );
    } catch (e) {
      debugPrint('Health Connect fetch failed: $e');
      return _failureSummary(today);
    }
  }

  Future<HealthSummary?> _notificationFallback() async {
    try {
      final enabled = await db.getSetting(
        SettingsKeys.notificationHealthEnabled,
      );
      if (enabled == 'false') return null;
      final state = await _notificationHealth.load();
      if (!state.supported || !state.accessGranted) return null;
      final sample = state.today;
      if (sample == null || !sample.hasData) return null;
      return HealthSummary(
        activeCalories: sample.activeCalories,
        steps: sample.steps,
        source: '通知 · ${sample.sourceLabel}',
        updatedAt: sample.updatedAt,
        access: HealthAccessState.authorized,
        fromNotification: true,
      );
    } catch (e) {
      debugPrint('Notification health fallback failed: $e');
      return null;
    }
  }

  /// Stores notification values for trends without ever overwriting real
  /// Health Connect samples. Cumulative daily values only move upwards.
  Future<void> _storeNotificationSample(
    DateTime today,
    HealthSummary summary,
  ) async {
    try {
      final existing = await db.getHealthSample(today);
      if (existing != null &&
          existing.source == 'health_connect' &&
          (existing.activeCalories > 0 || existing.steps > 0)) {
        return;
      }
      var active = summary.activeCalories;
      var steps = summary.steps;
      if (existing != null && existing.source == 'notification') {
        active = math.max(active, existing.activeCalories);
        steps = math.max(steps, existing.steps);
      }
      await db.upsertHealthSample(
        HealthSamplesCompanion.insert(
          day: today,
          source: 'notification',
          activeCalories: Value(active),
          totalCalories: Value(active),
          steps: Value(steps),
        ),
      );
    } catch (e) {
      debugPrint('Notification health sample write failed: $e');
    }
  }

  /// Runs only from an explicit user action (installing or tapping 去授权).
  /// Never checks or requests permissions from [fetchToday].
  Future<HealthSummary> authorize() async {
    try {
      await _adapter.configure();
      var sdkStatus =
          await _adapter.status() ?? HealthConnectSdkStatus.sdkUnavailable;
      if (sdkStatus ==
          HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired) {
        await _adapter.installHealthConnect();
        sdkStatus =
            await _adapter.status() ?? HealthConnectSdkStatus.sdkUnavailable;
      }
      if (sdkStatus != HealthConnectSdkStatus.sdkAvailable) {
        return _sdkSummary(sdkStatus);
      }

      var stepsGranted = await _hasPermission(_stepsType);
      var activeCaloriesGranted = await _hasPermission(_activeCaloriesType);
      var basalGranted = await _hasPermission(_basalCaloriesType);
      var weightGranted = await _hasPermission(_weightType);
      if (!stepsGranted ||
          !activeCaloriesGranted ||
          !basalGranted ||
          !weightGranted) {
        final missingTypes = <HealthDataType>[
          if (!stepsGranted) _stepsType,
          if (!activeCaloriesGranted) _activeCaloriesType,
          if (!basalGranted) _basalCaloriesType,
          if (!weightGranted) _weightType,
        ];
        final granted = await _adapter.requestAuthorization(
          missingTypes,
          permissions: List<HealthDataAccess>.filled(
            missingTypes.length,
            HealthDataAccess.READ,
          ),
        );
        // The plugin only reports whether at least one permission may have
        // been granted, so re-check every type before trusting the result.
        debugPrint('Health Connect authorization dialog returned: $granted');
        stepsGranted = await _hasPermission(_stepsType);
        activeCaloriesGranted = await _hasPermission(_activeCaloriesType);
        basalGranted = await _hasPermission(_basalCaloriesType);
        weightGranted = await _hasPermission(_weightType);
      }

      if (!stepsGranted && !activeCaloriesGranted) {
        return HealthSummary.empty(
          access: HealthAccessState.unauthorized,
          message: '未获得健康数据读取权限，可点「去授权」重试，或在 Health Connect 中手动开启。',
        );
      }
      return await _readToday(
        sdkStatus: sdkStatus,
        stepsGranted: stepsGranted,
        activeCaloriesGranted: activeCaloriesGranted,
        basalGranted: basalGranted,
        weightGranted: weightGranted,
      );
    } catch (e) {
      debugPrint('Health Connect authorize failed: $e');
      return HealthSummary.empty(
        access: HealthAccessState.failed,
        message: '授权 Health Connect 失败，请稍后重试，并确认设备已安装并登录 Health Connect。',
      );
    }
  }

  Future<HealthSummary> _readToday({
    required HealthConnectSdkStatus sdkStatus,
    required bool stepsGranted,
    required bool activeCaloriesGranted,
    required bool basalGranted,
    bool weightGranted = false,
  }) async {
    final today = startOfDay(DateTime.now());
    final now = DateTime.now();
    final types = <HealthDataType>[
      if (stepsGranted) _stepsType,
      if (activeCaloriesGranted) _activeCaloriesType,
    ];
    final points = await _adapter.readPoints(
      start: today,
      end: now,
      types: types,
    );
    final basalCalories = basalGranted
        ? await _readLatestBasalCalories()
        : null;
    final weight = weightGranted ? await _readLatestWeight() : null;
    if (weight != null) {
      await _importHealthWeight(weight.kg, weight.at);
    }

    var active = 0.0;
    var steps = 0;
    for (final point in points) {
      final value = point.value;
      if (value is! NumericHealthValue) continue;
      if (point.type == _activeCaloriesType) {
        active += value.numericValue.toDouble();
      } else if (point.type == _stepsType) {
        steps += value.numericValue.toInt();
      }
    }

    final hasData = active > 0 || steps > 0;
    final missing = <String>[
      if (!stepsGranted) '步数',
      if (!activeCaloriesGranted) '活动热量',
      if (!basalGranted) '基础代谢',
      if (!weightGranted) '体重',
    ];
    final summary = HealthSummary(
      activeCalories: active,
      steps: steps,
      source: 'Health Connect',
      updatedAt: now,
      access: resolveHealthAccess(
        sdkStatus: sdkStatus,
        stepsGranted: stepsGranted,
        activeCaloriesGranted: activeCaloriesGranted,
        hasData: hasData,
      ),
      message: missing.isEmpty
          ? null
          : '已连接，但缺少${missing.join('、')}的读取权限，可在 Health Connect 中补全授权。',
      stepsGranted: stepsGranted,
      activeCaloriesGranted: activeCaloriesGranted,
      basalGranted: basalGranted,
      basalCalories: basalCalories,
      weightGranted: weightGranted,
      latestWeightKg: weight?.kg,
      weightAt: weight?.at,
    );
    // An authorized Health Connect read with no samples must not erase values
    // that were already read from a health notification earlier today.
    final existing = await db.getHealthSample(today);
    if (hasData || existing?.source != 'notification') {
      await db.upsertHealthSample(
        HealthSamplesCompanion.insert(
          day: today,
          source: 'health_connect',
          activeCalories: Value(active),
          totalCalories: Value(active),
          steps: Value(steps),
        ),
      );
    }
    return summary;
  }

  /// Health Connect stores BMR as an instantaneous kcal/day record. Devices
  /// often write one record per day (and sometimes none for today), so look
  /// back a week and use the latest valid value.
  Future<double?> _readLatestBasalCalories() async {
    try {
      final now = DateTime.now();
      final points = await _adapter.readPoints(
        start: now.subtract(const Duration(days: 7)),
        end: now,
        types: const [_basalCaloriesType],
      );
      HealthDataPoint? latest;
      for (final point in points) {
        final value = point.value;
        if (value is! NumericHealthValue) continue;
        final numeric = value.numericValue.toDouble();
        if (!numeric.isFinite || numeric <= 0) continue;
        if (latest == null || point.dateTo.isAfter(latest.dateTo)) {
          latest = point;
        }
      }
      if (latest == null) return null;
      final value = (latest.value as NumericHealthValue).numericValue
          .toDouble();
      // Guard against unit mistakes or placeholder records.
      if (value < 500 || value > 5000) return null;
      return value;
    } catch (e) {
      debugPrint('Health Connect BMR read failed: $e');
      return null;
    }
  }

  /// Health Connect weight records are point-in-time kilograms. Look back 30
  /// days and use the newest plausible value (20–300 kg).
  Future<({double kg, DateTime at})?> _readLatestWeight() async {
    try {
      final now = DateTime.now();
      final points = await _adapter.readPoints(
        start: now.subtract(const Duration(days: 30)),
        end: now,
        types: const [_weightType],
      );
      ({double kg, DateTime at})? latest;
      for (final point in points) {
        final value = point.value;
        if (value is! NumericHealthValue) continue;
        final numeric = value.numericValue.toDouble();
        if (!numeric.isFinite || numeric < 20 || numeric > 300) continue;
        if (latest == null || point.dateTo.isAfter(latest.at)) {
          latest = (kg: numeric, at: point.dateTo);
        }
      }
      return latest;
    } catch (e) {
      debugPrint('Health Connect weight read failed: $e');
      return null;
    }
  }

  /// Writes the latest Health Connect weight into the local weight log, once
  /// per calendar day, and moves the profile weight forward when it is newest.
  Future<void> _importHealthWeight(double kg, DateTime at) async {
    try {
      final existing = await db.getWeightLogs();
      final sameDay = existing.any((log) => isSameDay(log.loggedAt, at));
      var changed = false;
      if (!sameDay) {
        await db.addWeightLog(
          WeightLogsCompanion.insert(
            id: 'hc-${at.millisecondsSinceEpoch}',
            weightKg: kg,
            loggedAt: at,
            note: const Value('Health Connect'),
          ),
        );
        changed = true;
      }
      final newest = existing.isEmpty || !at.isBefore(existing.last.loggedAt);
      if (newest) {
        final profile = await db.getProfile();
        if (profile != null && (profile.weightKg - kg).abs() >= 0.05) {
          await db.updateProfileWeight(kg);
        }
      }
      if (changed) {
        await db.setSetting(
          SettingsKeys.healthWeightSyncedAt,
          DateTime.now().millisecondsSinceEpoch.toString(),
        );
      }
    } catch (e) {
      debugPrint('Health Connect weight import failed: $e');
    }
  }

  Future<bool> _hasPermission(HealthDataType type) async {
    final granted = await _adapter.hasPermissions(
      [type],
      permissions: const [HealthDataAccess.READ],
    );
    return granted ?? false;
  }

  HealthSummary _sdkSummary(HealthConnectSdkStatus status) {
    if (status == HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired) {
      return const HealthSummary(
        activeCalories: 0,
        steps: 0,
        source: '需要安装',
        access: HealthAccessState.needsInstallOrUpdate,
        message: '需要安装或更新 Health Connect 后才能读取步数与活动热量。',
        canInstall: true,
      );
    }
    return HealthSummary.empty(
      access: HealthAccessState.unavailable,
      message: '当前设备、工作资料或隐私空间不支持 Health Connect，无法读取步数与活动热量。',
    );
  }

  Future<HealthSummary> _failureSummary(DateTime today) async {
    try {
      final cached = await db.getHealthSample(today);
      if (cached != null) {
        return HealthSummary(
          activeCalories: cached.activeCalories,
          steps: cached.steps,
          source: cached.source,
          updatedAt: cached.updatedAt,
          stale: true,
          access: HealthAccessState.failed,
          fromNotification: cached.source == 'notification',
          message: '读取 Health Connect 失败，当前显示上次同步的数据，请稍后重试。',
        );
      }
    } catch (e) {
      debugPrint('Health Connect cached sample read failed: $e');
    }
    return HealthSummary.empty(
      access: HealthAccessState.failed,
      message: '读取 Health Connect 失败，请稍后重试，并确认设备已安装并登录 Health Connect。',
    );
  }

  Future<double> sevenDayAverageActiveCalories() async {
    final today = startOfDay(DateTime.now());
    final start = today.subtract(const Duration(days: 7));
    final samples = await db.getHealthSamplesBetween(start, today);
    return averageCompletedDayActiveCalories(samples: samples, today: today);
  }

  HealthSummary _demoSummary() {
    final now = DateTime.now();
    final dayFraction = ((now.hour * 60 + now.minute) / (24 * 60)).clamp(
      0.15,
      1.0,
    );
    final baseActive = 380 + (now.day % 7) * 22;
    final active = baseActive * dayFraction;
    final steps = (7000 + (now.day % 5) * 900) * dayFraction;
    return HealthSummary(
      activeCalories: active,
      steps: steps.round(),
      source: '演示数据',
      updatedAt: now,
      access: HealthAccessState.demo,
    );
  }
}
