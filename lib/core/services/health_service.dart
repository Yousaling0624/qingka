import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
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

/// Seam over the Android runtime permission that Health Connect requires
/// before an app may read step data.
abstract class HealthPermissionAdapter {
  Future<bool> hasActivityRecognition();

  Future<bool> requestActivityRecognition();
}

class MethodChannelHealthPermissionAdapter implements HealthPermissionAdapter {
  static const _channel = MethodChannel('qingka/health_permissions');

  @override
  Future<bool> hasActivityRecognition() async {
    try {
      return await _channel.invokeMethod<bool>('hasActivityRecognition') ??
          true;
    } on MissingPluginException {
      // Non-Android platforms do not have Android's runtime permission.
      return true;
    } catch (e) {
      debugPrint('Activity recognition permission check failed: $e');
      // Let Health Connect report the real permission error instead of
      // blocking the whole integration because the helper channel failed.
      return true;
    }
  }

  @override
  Future<bool> requestActivityRecognition() async {
    try {
      return await _channel.invokeMethod<bool>('requestActivityRecognition') ??
          false;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('Activity recognition permission request failed: $e');
      return false;
    }
  }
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

DateTime? _latestTimestamp(DateTime? first, DateTime? second) {
  if (first == null) return second;
  if (second == null) return first;
  return second.isAfter(first) ? second : first;
}

/// Picks the summary the home page should show.
///
/// Health Connect stays authoritative for every metric it can provide.
/// Notifications fill only the missing metric, so partial Health Connect data
/// and notification data can coexist without masking each other.
HealthSummary selectHealthSummary({
  required HealthSummary healthConnect,
  HealthSummary? notification,
}) {
  if (notification == null) return healthConnect;

  final fillActiveCalories =
      healthConnect.activeCalories <= 0 && notification.activeCalories > 0;
  final fillSteps = healthConnect.steps <= 0 && notification.steps > 0;
  if (!fillActiveCalories && !fillSteps) return healthConnect;

  final keepsHealthConnectActive =
      !fillActiveCalories && healthConnect.activeCalories > 0;
  final keepsHealthConnectSteps = !fillSteps && healthConnect.steps > 0;
  final mixedSources =
      (fillActiveCalories || fillSteps) &&
      (keepsHealthConnectActive || keepsHealthConnectSteps);

  return HealthSummary(
    activeCalories: fillActiveCalories
        ? notification.activeCalories
        : healthConnect.activeCalories,
    steps: fillSteps ? notification.steps : healthConnect.steps,
    source: mixedSources
        ? '${healthConnect.source} + ${notification.source}'
        : notification.source,
    updatedAt: _latestTimestamp(
      healthConnect.updatedAt,
      notification.updatedAt,
    ),
    stale: mixedSources
        ? healthConnect.stale && notification.stale
        : notification.stale,
    access: notification.authorized
        ? HealthAccessState.authorized
        : healthConnect.access,
    message: healthConnect.hasData
        ? healthConnect.message
        : notification.message,
    stepsGranted: healthConnect.stepsGranted,
    activeCaloriesGranted: healthConnect.activeCaloriesGranted,
    basalGranted: healthConnect.basalGranted,
    basalCalories: healthConnect.basalCalories,
    weightGranted: healthConnect.weightGranted,
    latestWeightKg: healthConnect.latestWeightKg,
    weightAt: healthConnect.weightAt,
    canInstall: healthConnect.canInstall,
    fromNotification: true,
    stepsFromNotification: fillSteps,
    activeCaloriesFromNotification: fillActiveCalories,
    notificationSourceLabel: notification.source,
  );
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
            sample.source != HealthSampleSource.demo &&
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
    HealthPermissionAdapter? permissionAdapter,
    NotificationHealthService? notificationHealth,
    DateTime Function()? clock,
  }) : _adapter = adapter ?? PluginHealthAdapter(),
       _permissionAdapter =
           permissionAdapter ?? MethodChannelHealthPermissionAdapter(),
       _notificationHealth =
           notificationHealth ?? NotificationHealthService(clock: clock),
       _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final HealthAdapter _adapter;
  final HealthPermissionAdapter _permissionAdapter;
  final NotificationHealthService _notificationHealth;
  final DateTime Function() _clock;

  static const _stepsType = HealthDataType.STEPS;
  static const _activeCaloriesType = HealthDataType.ACTIVE_ENERGY_BURNED;
  static const _basalCaloriesType = HealthDataType.BASAL_ENERGY_BURNED;
  static const _weightType = HealthDataType.WEIGHT;

  Future<HealthSummary> fetchToday({bool demo = false}) async {
    final now = _clock();
    final today = startOfDay(now);
    if (demo) {
      return _demoSummary(now);
    }

    final healthConnect = await fetchHealthConnectStatus();
    if (healthConnect.authorized &&
        healthConnect.activeCalories > 0 &&
        healthConnect.steps > 0) {
      return healthConnect;
    }
    final notification = await _notificationFallback();
    final selected = selectHealthSummary(
      healthConnect: healthConnect,
      notification: notification,
    );
    if (selected.usesNotification) {
      await _storeNotificationSample(today, selected);
    }
    return selected;
  }

  /// Health Connect only, without the notification fallback. The settings page
  /// shows this under the Health Connect card so the two sources stay legible.
  Future<HealthSummary> fetchHealthConnectStatus() async {
    final today = startOfDay(_clock());
    try {
      await _adapter.configure();
      final sdkStatus =
          await _adapter.status() ?? HealthConnectSdkStatus.sdkUnavailable;
      if (sdkStatus != HealthConnectSdkStatus.sdkAvailable) {
        return _sdkSummary(sdkStatus);
      }

      // Ask per type because Health Connect returns true only when every type
      // in one call is granted; partial grants are common and allowed here.
      // Reading steps additionally requires Android's runtime
      // ACTIVITY_RECOGNITION permission. Status checks must never prompt, so
      // only an explicit authorize() call can request it.
      final activityRecognitionGranted = await _permissionAdapter
          .hasActivityRecognition();
      final stepsGranted =
          activityRecognitionGranted && await _hasPermission(_stepsType);
      final activeCaloriesGranted = await _hasPermission(_activeCaloriesType);
      final basalGranted = await _hasPermission(_basalCaloriesType);
      final weightGranted = await _hasPermission(_weightType);
      if (!stepsGranted && !activeCaloriesGranted) {
        return HealthSummary.empty(
          access: HealthAccessState.unauthorized,
          message: activityRecognitionGranted
              ? '尚未授权健康数据，点「去授权」读取步数、活动热量、基础代谢与体重'
              : '尚未开启运动识别权限，点「去授权」后才能读取步数；也可一并授权活动热量、基础代谢与体重',
        );
      }
      return await _readToday(
        sdkStatus: sdkStatus,
        stepsGranted: stepsGranted,
        activeCaloriesGranted: activeCaloriesGranted,
        basalGranted: basalGranted,
        weightGranted: weightGranted,
        activityRecognitionGranted: activityRecognitionGranted,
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
        stepsFromNotification: sample.steps > 0,
        activeCaloriesFromNotification: sample.activeCalories > 0,
        notificationSourceLabel: sample.sourceLabel,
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
      final cached = existing?.source == HealthSampleSource.demo
          ? null
          : existing;
      final activeFromHealthConnect =
          summary.activeCalories > 0 && !summary.activeCaloriesFromNotification;
      final stepsFromHealthConnect =
          summary.steps > 0 && !summary.stepsFromNotification;
      // Health Connect is authoritative for a metric it provided. For a
      // notification-filled metric, keep the largest cumulative value observed
      // today so older notifications cannot move the stored day backwards.
      final active = activeFromHealthConnect
          ? summary.activeCalories
          : math.max(summary.activeCalories, cached?.activeCalories ?? 0);
      final steps = stepsFromHealthConnect
          ? summary.steps
          : math.max(summary.steps, cached?.steps ?? 0);
      final cachedCarriedData =
          cached != null &&
          (active > summary.activeCalories || steps > summary.steps);
      final hasHealthConnectActivity =
          summary.hasHealthConnectActivity ||
          (cachedCarriedData &&
              cached.source != HealthSampleSource.notification);
      final source = hasHealthConnectActivity
          ? HealthSampleSource.mixed
          : HealthSampleSource.notification;
      await db.upsertHealthSample(
        HealthSamplesCompanion.insert(
          day: today,
          source: source,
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

      // Health Connect only exposes step records when the app also holds
      // Android's ACTIVITY_RECOGNITION runtime permission. Ask for it first so
      // the subsequent Health Connect dialog can grant a usable step permission.
      var activityRecognitionGranted = await _permissionAdapter
          .hasActivityRecognition();
      if (!activityRecognitionGranted) {
        activityRecognitionGranted = await _permissionAdapter
            .requestActivityRecognition();
        debugPrint(
          'Activity recognition permission returned: $activityRecognitionGranted',
        );
      }

      var healthConnectStepsGranted = await _hasPermission(_stepsType);
      var activeCaloriesGranted = await _hasPermission(_activeCaloriesType);
      var basalGranted = await _hasPermission(_basalCaloriesType);
      var weightGranted = await _hasPermission(_weightType);
      if (!healthConnectStepsGranted ||
          !activeCaloriesGranted ||
          !basalGranted ||
          !weightGranted) {
        final missingTypes = <HealthDataType>[
          if (!healthConnectStepsGranted) _stepsType,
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
        activityRecognitionGranted = await _permissionAdapter
            .hasActivityRecognition();
        healthConnectStepsGranted = await _hasPermission(_stepsType);
        activeCaloriesGranted = await _hasPermission(_activeCaloriesType);
        basalGranted = await _hasPermission(_basalCaloriesType);
        weightGranted = await _hasPermission(_weightType);
      }

      final stepsGranted =
          activityRecognitionGranted && healthConnectStepsGranted;
      if (!stepsGranted && !activeCaloriesGranted) {
        return HealthSummary.empty(
          access: HealthAccessState.unauthorized,
          message: activityRecognitionGranted
              ? '未获得健康数据读取权限，可点「去授权」重试，或在 Health Connect 中手动开启。'
              : '未获得运动识别权限，无法读取步数。请在系统设置中允许轻卡的运动识别（身体活动）权限后重试。',
        );
      }
      return await _readToday(
        sdkStatus: sdkStatus,
        stepsGranted: stepsGranted,
        activeCaloriesGranted: activeCaloriesGranted,
        basalGranted: basalGranted,
        weightGranted: weightGranted,
        activityRecognitionGranted: activityRecognitionGranted,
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
    bool activityRecognitionGranted = true,
  }) async {
    final now = _clock();
    final today = startOfDay(now);
    // Read each metric separately so a failure for one type (for example a
    // revoked system permission for steps) cannot discard the other metric.
    final stepsPoints = stepsGranted
        ? await _readTypeOrNull(_stepsType, start: today, end: now)
        : null;
    final activePoints = activeCaloriesGranted
        ? await _readTypeOrNull(_activeCaloriesType, start: today, end: now)
        : null;
    final stepsReadFailed = stepsGranted && stepsPoints == null;
    final activeReadFailed = activeCaloriesGranted && activePoints == null;
    if ((!stepsGranted || stepsReadFailed) &&
        (!activeCaloriesGranted || activeReadFailed)) {
      return _failureSummary(today);
    }

    final basalCalories = basalGranted
        ? await _readLatestBasalCalories()
        : null;
    final weight = weightGranted ? await _readLatestWeight() : null;
    if (weight != null) {
      await _importHealthWeight(weight.kg, weight.at);
    }

    var active = 0.0;
    var steps = 0;
    for (final point in activePoints ?? const <HealthDataPoint>[]) {
      final value = point.value;
      if (value is! NumericHealthValue) continue;
      active += value.numericValue.toDouble();
    }
    for (final point in stepsPoints ?? const <HealthDataPoint>[]) {
      final value = point.value;
      if (value is! NumericHealthValue) continue;
      steps += value.numericValue.toInt();
    }

    // Keep the last Health Connect value for the failed metric instead of
    // flashing zero or wiping it from today's cache.
    final existing = await db.getHealthSample(today);
    final cachedHealthConnect =
        existing?.source == HealthSampleSource.healthConnect ? existing : null;
    if (activeReadFailed && cachedHealthConnect != null) {
      active = math.max(active, cachedHealthConnect.activeCalories);
    }
    if (stepsReadFailed && cachedHealthConnect != null) {
      steps = math.max(steps, cachedHealthConnect.steps);
    }

    final hasData = active > 0 || steps > 0;
    final missing = <String>[
      if (!stepsGranted) activityRecognitionGranted ? '步数' : '运动识别（步数）',
      if (!activeCaloriesGranted) '活动热量',
      if (!basalGranted) '基础代谢',
      if (!weightGranted) '体重',
    ];
    final failed = <String>[
      if (stepsReadFailed) '步数',
      if (activeReadFailed) '活动热量',
    ];
    final issues = <String>[
      if (missing.isNotEmpty) '缺少${missing.join('、')}的读取权限',
      if (failed.isNotEmpty) '${failed.join('、')}读取失败',
    ];
    final message = !stepsGranted && !activityRecognitionGranted
        ? '已连接，但尚未开启系统「运动识别」权限，无法读取步数；请点「补全授权」或到系统设置 → 应用 → 轻卡 → 权限中开启。'
        : issues.isEmpty
        ? null
        : '已连接，但${issues.join('，')}，可点「补全授权」或在 Health Connect 中调整权限。';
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
      message: message,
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
    if (hasData ||
        failed.isNotEmpty ||
        existing?.source != HealthSampleSource.notification) {
      final cachedNotification =
          existing != null &&
              existing.source != HealthSampleSource.demo &&
              existing.source != HealthSampleSource.healthConnect
          ? existing
          : null;
      final storedActive = math.max(
        active,
        cachedNotification?.activeCalories ?? 0,
      );
      final storedSteps = math.max(steps, cachedNotification?.steps ?? 0);
      final carriedNotification =
          cachedNotification != null &&
          (storedActive > active || storedSteps > steps);
      final storedSource = !carriedNotification
          ? HealthSampleSource.healthConnect
          : hasData
          ? HealthSampleSource.mixed
          : cachedNotification.source;
      await db.upsertHealthSample(
        HealthSamplesCompanion.insert(
          day: today,
          source: storedSource,
          activeCalories: Value(storedActive),
          totalCalories: Value(storedActive),
          steps: Value(storedSteps),
        ),
      );
    }
    return summary;
  }

  Future<List<HealthDataPoint>?> _readTypeOrNull(
    HealthDataType type, {
    required DateTime start,
    required DateTime end,
  }) async {
    try {
      return await _adapter.readPoints(start: start, end: end, types: [type]);
    } catch (e) {
      debugPrint('Health Connect ${type.name} read failed: $e');
      return null;
    }
  }

  /// Health Connect stores BMR as an instantaneous kcal/day record. Devices
  /// often write one record per day (and sometimes none for today), so look
  /// back a week and use the latest valid value.
  Future<double?> _readLatestBasalCalories() async {
    try {
      final now = _clock();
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
      final now = _clock();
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
          _clock().millisecondsSinceEpoch.toString(),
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
      if (cached != null && cached.source != HealthSampleSource.demo) {
        final fromNotification =
            cached.source == HealthSampleSource.notification ||
            cached.source == HealthSampleSource.mixed;
        return HealthSummary(
          activeCalories: cached.activeCalories,
          steps: cached.steps,
          source: cached.source,
          updatedAt: cached.updatedAt,
          stale: true,
          access: HealthAccessState.failed,
          fromNotification: fromNotification,
          stepsFromNotification:
              cached.source == HealthSampleSource.notification,
          activeCaloriesFromNotification:
              cached.source == HealthSampleSource.notification,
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
    final today = startOfDay(_clock());
    final start = today.subtract(const Duration(days: 7));
    final samples = await db.getHealthSamplesBetween(start, today);
    return averageCompletedDayActiveCalories(samples: samples, today: today);
  }

  HealthSummary _demoSummary(DateTime now) {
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
