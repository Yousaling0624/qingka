import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/health_service.dart';

HealthSummary _summary({
  required HealthAccessState access,
  bool stepsGranted = true,
  bool activeCaloriesGranted = true,
  double activeCalories = 120,
  int steps = 3400,
}) {
  return HealthSummary(
    activeCalories: activeCalories,
    steps: steps,
    source: 'Health Connect',
    access: access,
    stepsGranted: stepsGranted,
    activeCaloriesGranted: activeCaloriesGranted,
  );
}

void main() {
  group('resolveHealthAccess', () {
    test('SDK unavailable maps to unavailable', () {
      expect(
        resolveHealthAccess(
          sdkStatus: HealthConnectSdkStatus.sdkUnavailable,
          stepsGranted: false,
          activeCaloriesGranted: false,
          hasData: false,
        ),
        HealthAccessState.unavailable,
      );
    });

    test('provider update required maps to needsInstallOrUpdate', () {
      expect(
        resolveHealthAccess(
          sdkStatus:
              HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired,
          stepsGranted: true,
          activeCaloriesGranted: true,
          hasData: true,
        ),
        HealthAccessState.needsInstallOrUpdate,
      );
    });

    test('no granted permission maps to unauthorized', () {
      expect(
        resolveHealthAccess(
          sdkStatus: HealthConnectSdkStatus.sdkAvailable,
          stepsGranted: false,
          activeCaloriesGranted: false,
          hasData: false,
        ),
        HealthAccessState.unauthorized,
      );
    });

    test('partial permission with data maps to authorized', () {
      expect(
        resolveHealthAccess(
          sdkStatus: HealthConnectSdkStatus.sdkAvailable,
          stepsGranted: true,
          activeCaloriesGranted: false,
          hasData: true,
        ),
        HealthAccessState.authorized,
      );
    });

    test('permission granted without data maps to authorizedNoData', () {
      expect(
        resolveHealthAccess(
          sdkStatus: HealthConnectSdkStatus.sdkAvailable,
          stepsGranted: true,
          activeCaloriesGranted: false,
          hasData: false,
        ),
        HealthAccessState.authorizedNoData,
      );
    });

    test('both permissions with data maps to authorized', () {
      expect(
        resolveHealthAccess(
          sdkStatus: HealthConnectSdkStatus.sdkAvailable,
          stepsGranted: true,
          activeCaloriesGranted: true,
          hasData: true,
        ),
        HealthAccessState.authorized,
      );
    });
  });

  group('selectHealthSummary', () {
    HealthSummary notification() => const HealthSummary(
      activeCalories: 280,
      steps: 7200,
      source: '通知 · 华为运动健康',
      access: HealthAccessState.authorized,
      fromNotification: true,
    );

    test('Health Connect with data stays authoritative', () {
      final selected = selectHealthSummary(
        healthConnect: _summary(access: HealthAccessState.authorized),
        notification: notification(),
      );
      expect(selected.source, 'Health Connect');
      expect(selected.fromNotification, isFalse);
    });

    test('notification fills in when Health Connect has no data', () {
      final selected = selectHealthSummary(
        healthConnect: _summary(
          access: HealthAccessState.authorizedNoData,
          activeCalories: 0,
          steps: 0,
        ),
        notification: notification(),
      );
      expect(selected.source, '通知 · 华为运动健康');
      expect(selected.fromNotification, isTrue);
      expect(selected.activeCalories, 280);
    });

    test('notification fills in when Health Connect is unauthorized', () {
      final selected = selectHealthSummary(
        healthConnect: HealthSummary.empty(
          access: HealthAccessState.unauthorized,
        ),
        notification: notification(),
      );
      expect(selected.fromNotification, isTrue);
    });

    test('no notification leaves the Health Connect summary untouched', () {
      final healthConnect = _summary(access: HealthAccessState.authorized);
      expect(
        selectHealthSummary(healthConnect: healthConnect),
        same(healthConnect),
      );
    });
  });

  group('HealthSummary basal metabolism', () {
    test('hasBasalCalories requires a positive measured value', () {
      final summary = _summary(access: HealthAccessState.authorized);
      expect(summary.hasBasalCalories, isFalse);
      expect(summary.basalCalories, isNull);

      const measured = HealthSummary(
        activeCalories: 0,
        steps: 0,
        source: 'Health Connect',
        basalGranted: true,
        basalCalories: 2504,
      );
      expect(measured.hasBasalCalories, isTrue);
    });

    test('withBasalFrom keeps notification values and adds BMR', () {
      const notification = HealthSummary(
        activeCalories: 280,
        steps: 7200,
        source: '通知 · 华为运动健康',
        access: HealthAccessState.authorized,
        fromNotification: true,
      );
      const healthConnect = HealthSummary(
        activeCalories: 0,
        steps: 0,
        source: 'Health Connect',
        access: HealthAccessState.authorizedNoData,
        basalGranted: true,
        basalCalories: 2504,
      );

      final merged = notification.withBasalFrom(healthConnect);

      expect(merged.activeCalories, 280);
      expect(merged.steps, 7200);
      expect(merged.source, '通知 · 华为运动健康');
      expect(merged.fromNotification, isTrue);
      expect(merged.basalGranted, isTrue);
      expect(merged.basalCalories, 2504);
      expect(merged.hasBasalCalories, isTrue);
    });

    test('withBasalFrom does not invent a BMR when the source has none', () {
      const notification = HealthSummary(
        activeCalories: 280,
        steps: 7200,
        source: '通知 · 华为运动健康',
        access: HealthAccessState.authorized,
        fromNotification: true,
      );

      final merged = notification.withBasalFrom(
        _summary(access: HealthAccessState.authorizedNoData),
      );

      expect(merged.hasBasalCalories, isFalse);
      expect(merged.basalGranted, isFalse);
    });
  });

  group('HealthSummary derived flags', () {
    test('authorized connection exposes numbers and is not demo', () {
      final summary = _summary(access: HealthAccessState.authorized);
      expect(summary.authorized, isTrue);
      expect(summary.partiallyGranted, isFalse);
      expect(summary.isDemo, isFalse);
    });

    test('authorizedNoData still counts as authorized', () {
      final summary = _summary(
        access: HealthAccessState.authorizedNoData,
        activeCalories: 0,
        steps: 0,
      );
      expect(summary.authorized, isTrue);
      expect(summary.hasData, isFalse);
    });

    test('missing one type permission marks the summary as partial', () {
      final summary = _summary(
        access: HealthAccessState.authorized,
        stepsGranted: true,
        activeCaloriesGranted: false,
      );
      expect(summary.partiallyGranted, isTrue);
    });

    test('demo access is demo only and never authorized', () {
      final summary = _summary(
        access: HealthAccessState.demo,
        activeCalories: 350,
        steps: 6288,
      );
      expect(summary.isDemo, isTrue);
      expect(summary.authorized, isFalse);
      expect(summary.hasData, isTrue);
    });

    test('failed access is neither authorized nor demo', () {
      final summary = _summary(access: HealthAccessState.failed);
      expect(summary.authorized, isFalse);
      expect(summary.isDemo, isFalse);
    });
  });

  group('averageCompletedDayActiveCalories', () {
    HealthSample sample(DateTime day, double active) => HealthSample(
      day: day,
      activeCalories: active,
      totalCalories: active,
      steps: 1000,
      source: 'health_connect',
      updatedAt: day,
    );

    final today = DateTime(2026, 12, 14);
    final yesterday = today.subtract(const Duration(days: 1));

    test('ignores today and averages available complete days', () {
      expect(
        averageCompletedDayActiveCalories(
          samples: [sample(today, 52)],
          today: today,
        ),
        0,
      );
      expect(
        averageCompletedDayActiveCalories(
          samples: [sample(today, 52), sample(yesterday, 300)],
          today: today,
        ),
        300,
      );
      expect(
        averageCompletedDayActiveCalories(
          samples: [
            sample(today, 52),
            sample(yesterday, 300),
            sample(today.subtract(const Duration(days: 2)), 200),
          ],
          today: today,
        ),
        250,
      );
    });

    test('averages complete days and ignores stale samples', () {
      final average = averageCompletedDayActiveCalories(
        samples: [
          sample(today, 52),
          sample(yesterday, 300),
          sample(today.subtract(const Duration(days: 2)), 200),
          sample(today.subtract(const Duration(days: 3)), 400),
          sample(today.subtract(const Duration(days: 8)), 900),
        ],
        today: today,
      );
      expect(average, closeTo(300, 0.01));
    });
  });

  group('Health Connect weight', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() => db.close());

    Future<void> seedProfile() async {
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
    }

    test(
      'authorized weight is imported once per day and updates profile',
      () async {
        await seedProfile();
        final at = DateTime.now().subtract(const Duration(hours: 2));
        final adapter = _FakeHealthAdapter(
          sdkStatus: HealthConnectSdkStatus.sdkAvailable,
          granted: {
            HealthDataType.STEPS,
            HealthDataType.ACTIVE_ENERGY_BURNED,
            HealthDataType.BASAL_ENERGY_BURNED,
            HealthDataType.WEIGHT,
          },
          points: {
            HealthDataType.WEIGHT: [
              _weightPoint(74.2, at),
              _weightPoint(74.4, at.add(const Duration(minutes: 10))),
            ],
          },
        );
        final service = HealthService(db, adapter: adapter);

        final summary = await service.fetchHealthConnectStatus();

        expect(summary.weightGranted, isTrue);
        expect(summary.hasWeight, isTrue);
        expect(summary.latestWeightKg, 74.4);
        expect(summary.weightAt, at.add(const Duration(minutes: 10)));
        final logs = await db.getWeightLogs();
        expect(logs, hasLength(1));
        expect(logs.single.weightKg, 74.4);
        expect(logs.single.note, 'Health Connect');
        final profile = await db.getProfile();
        expect(profile!.weightKg, 74.4);
        expect(
          await db.getSetting(SettingsKeys.healthWeightSyncedAt),
          isNotNull,
        );

        // A second sync the same day must not insert a duplicate log.
        await service.fetchHealthConnectStatus();
        expect(await db.getWeightLogs(), hasLength(1));
      },
    );

    test(
      'missing weight permission is reported in the summary message',
      () async {
        await seedProfile();
        final adapter = _FakeHealthAdapter(
          sdkStatus: HealthConnectSdkStatus.sdkAvailable,
          granted: {
            HealthDataType.STEPS,
            HealthDataType.ACTIVE_ENERGY_BURNED,
            HealthDataType.BASAL_ENERGY_BURNED,
          },
        );
        final service = HealthService(db, adapter: adapter);

        final summary = await service.fetchHealthConnectStatus();

        expect(summary.weightGranted, isFalse);
        expect(summary.hasWeight, isFalse);
        expect(summary.message, contains('体重'));
        expect(await db.getWeightLogs(), isEmpty);
      },
    );
  });
}

class _FakeHealthAdapter implements HealthAdapter {
  _FakeHealthAdapter({
    required this.sdkStatus,
    required this.granted,
    this.points = const {},
  });

  final HealthConnectSdkStatus sdkStatus;
  final Set<HealthDataType> granted;
  final Map<HealthDataType, List<HealthDataPoint>> points;

  @override
  Future<void> configure() async {}

  @override
  Future<HealthConnectSdkStatus?> status() async => sdkStatus;

  @override
  Future<bool?> hasPermissions(
    List<HealthDataType> types, {
    List<HealthDataAccess>? permissions,
  }) async => types.every(granted.contains);

  @override
  Future<bool> requestAuthorization(
    List<HealthDataType> types, {
    List<HealthDataAccess>? permissions,
  }) async => true;

  @override
  Future<void> installHealthConnect() async {}

  @override
  Future<List<HealthDataPoint>> readPoints({
    required DateTime start,
    required DateTime end,
    required List<HealthDataType> types,
  }) async {
    return [for (final type in types) ...?points[type]];
  }
}

HealthDataPoint _weightPoint(double kg, DateTime at) {
  return HealthDataPoint(
    uuid: 'weight-${at.millisecondsSinceEpoch}',
    value: NumericHealthValue(numericValue: kg),
    type: HealthDataType.WEIGHT,
    unit: HealthDataUnit.KILOGRAM,
    dateFrom: at,
    dateTo: at,
    sourcePlatform: HealthPlatformType.googleHealthConnect,
    sourceDeviceId: 'test-device',
    sourceId: 'test-source',
    sourceName: 'test',
  );
}
