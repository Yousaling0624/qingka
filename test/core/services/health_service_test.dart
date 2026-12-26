import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/health_service.dart';
import 'package:qingka/core/services/notification_health_service.dart';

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

    test('notification fills missing active calories per metric', () {
      final selected = selectHealthSummary(
        healthConnect: _summary(
          access: HealthAccessState.authorized,
          activeCalories: 0,
          steps: 5000,
        ),
        notification: notification(),
      );

      expect(selected.activeCalories, 280);
      expect(selected.steps, 5000);
      expect(selected.activeCaloriesFromNotification, isTrue);
      expect(selected.stepsFromNotification, isFalse);
      expect(selected.source, contains('Health Connect'));
      expect(selected.source, contains('通知'));
    });

    test('notification fills missing steps per metric', () {
      final selected = selectHealthSummary(
        healthConnect: _summary(
          access: HealthAccessState.authorized,
          activeCalories: 250,
          steps: 0,
        ),
        notification: notification(),
      );

      expect(selected.activeCalories, 250);
      expect(selected.steps, 7200);
      expect(selected.activeCaloriesFromNotification, isFalse);
      expect(selected.stepsFromNotification, isTrue);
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
    HealthSample sample(
      DateTime day,
      double active, {
      String source = HealthSampleSource.healthConnect,
    }) => HealthSample(
      day: day,
      activeCalories: active,
      totalCalories: active,
      steps: 1000,
      source: source,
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

    test('ignores legacy demo samples', () {
      final average = averageCompletedDayActiveCalories(
        samples: [
          sample(yesterday, 300),
          sample(
            today.subtract(const Duration(days: 2)),
            900,
            source: HealthSampleSource.demo,
          ),
        ],
        today: today,
      );

      expect(average, 300);
    });
  });

  group('HealthService demo and provenance', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() => db.close());

    test('demo summary is never persisted as health history', () async {
      final now = DateTime(2026, 12, 14, 10, 30);
      final service = HealthService(db, clock: () => now);

      final summary = await service.fetchToday(demo: true);

      expect(summary.isDemo, isTrue);
      expect(
        await db.getHealthSamplesBetween(
          now.subtract(const Duration(days: 1)),
          now.add(const Duration(days: 1)),
        ),
        isEmpty,
      );
    });

    test(
      'fetchToday combines Health Connect and notification per metric',
      () async {
        final now = DateTime(2026, 12, 14, 10, 30);
        final adapter = _FakeHealthAdapter(
          sdkStatus: HealthConnectSdkStatus.sdkAvailable,
          granted: {HealthDataType.STEPS, HealthDataType.ACTIVE_ENERGY_BURNED},
          points: {
            HealthDataType.STEPS: [
              _numericPoint(HealthDataType.STEPS, 5000, now),
            ],
            HealthDataType.ACTIVE_ENERGY_BURNED: const [],
          },
        );
        final service = HealthService(
          db,
          adapter: adapter,
          permissionAdapter: _FakeHealthPermissionAdapter(),
          notificationHealth: _FakeNotificationHealthService(now),
          clock: () => now,
        );

        final summary = await service.fetchToday();

        expect(summary.activeCalories, 280);
        expect(summary.steps, 5000);
        expect(summary.activeCaloriesFromNotification, isTrue);
        expect(summary.stepsFromNotification, isFalse);

        final stored = await db.getHealthSample(now);
        expect(stored, isNotNull);
        expect(stored!.source, HealthSampleSource.mixed);
        expect(stored.activeCalories, 280);
        expect(stored.steps, 5000);
      },
    );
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
        final service = HealthService(
          db,
          adapter: adapter,
          permissionAdapter: _FakeHealthPermissionAdapter(),
        );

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
        final service = HealthService(
          db,
          adapter: adapter,
          permissionAdapter: _FakeHealthPermissionAdapter(),
        );

        final summary = await service.fetchHealthConnectStatus();

        expect(summary.weightGranted, isFalse);
        expect(summary.hasWeight, isFalse);
        expect(summary.message, contains('体重'));
        expect(await db.getWeightLogs(), isEmpty);
      },
    );
  });

  group('Health Connect permissions and partial reads', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() => db.close());

    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);

    test(
      'status reports missing activity recognition without prompting',
      () async {
        final adapter = _FakeHealthAdapter(
          sdkStatus: HealthConnectSdkStatus.sdkAvailable,
          granted: {HealthDataType.STEPS, HealthDataType.ACTIVE_ENERGY_BURNED},
          points: {
            HealthDataType.STEPS: [
              _numericPoint(HealthDataType.STEPS, 5000, now),
            ],
            HealthDataType.ACTIVE_ENERGY_BURNED: [
              _numericPoint(HealthDataType.ACTIVE_ENERGY_BURNED, 180, now),
            ],
          },
        );
        final permissions = _FakeHealthPermissionAdapter(granted: false);
        final service = HealthService(
          db,
          adapter: adapter,
          permissionAdapter: permissions,
        );

        final summary = await service.fetchHealthConnectStatus();

        expect(permissions.requestCount, 0);
        expect(summary.stepsGranted, isFalse);
        expect(summary.activeCaloriesGranted, isTrue);
        expect(summary.activeCalories, 180);
        expect(summary.steps, 0);
        expect(summary.message, contains('运动识别'));
        expect(
          adapter.readCalls.expand((types) => types),
          isNot(contains(HealthDataType.STEPS)),
        );
      },
    );

    test(
      'authorize requests runtime permission before Health Connect dialog',
      () async {
        final events = <String>[];
        final adapter = _FakeHealthAdapter(
          sdkStatus: HealthConnectSdkStatus.sdkAvailable,
          granted: {},
          points: {
            HealthDataType.STEPS: [
              _numericPoint(HealthDataType.STEPS, 5000, now),
            ],
            HealthDataType.ACTIVE_ENERGY_BURNED: [
              _numericPoint(HealthDataType.ACTIVE_ENERGY_BURNED, 180, now),
            ],
          },
          events: events,
        );
        final permissions = _FakeHealthPermissionAdapter(
          granted: false,
          grantOnRequest: true,
          events: events,
        );
        final service = HealthService(
          db,
          adapter: adapter,
          permissionAdapter: permissions,
        );

        final summary = await service.authorize();

        expect(permissions.requestCount, 1);
        expect(events, [
          'activity_recognition_request',
          'health_connect_request',
        ]);
        expect(summary.stepsGranted, isTrue);
        expect(summary.steps, 5000);
        expect(summary.activeCalories, 180);
      },
    );

    test('steps read failure keeps active calories', () async {
      final adapter = _FakeHealthAdapter(
        sdkStatus: HealthConnectSdkStatus.sdkAvailable,
        granted: {HealthDataType.STEPS, HealthDataType.ACTIVE_ENERGY_BURNED},
        points: {
          HealthDataType.ACTIVE_ENERGY_BURNED: [
            _numericPoint(HealthDataType.ACTIVE_ENERGY_BURNED, 250, now),
          ],
        },
        throwOnRead: {HealthDataType.STEPS},
      );
      final service = HealthService(
        db,
        adapter: adapter,
        permissionAdapter: _FakeHealthPermissionAdapter(),
      );

      final summary = await service.fetchHealthConnectStatus();

      expect(summary.access, HealthAccessState.authorized);
      expect(summary.activeCalories, 250);
      expect(summary.steps, 0);
      expect(summary.message, contains('步数读取失败'));
    });

    test(
      'keeps cached health-connect steps when only steps read fails',
      () async {
        await db.upsertHealthSample(
          HealthSamplesCompanion.insert(
            day: day,
            source: 'health_connect',
            activeCalories: const Value(120),
            totalCalories: const Value(120),
            steps: const Value(6000),
          ),
        );
        final adapter = _FakeHealthAdapter(
          sdkStatus: HealthConnectSdkStatus.sdkAvailable,
          granted: {HealthDataType.STEPS, HealthDataType.ACTIVE_ENERGY_BURNED},
          points: {
            HealthDataType.ACTIVE_ENERGY_BURNED: [
              _numericPoint(HealthDataType.ACTIVE_ENERGY_BURNED, 300, now),
            ],
          },
          throwOnRead: {HealthDataType.STEPS},
        );
        final service = HealthService(
          db,
          adapter: adapter,
          permissionAdapter: _FakeHealthPermissionAdapter(),
        );

        final summary = await service.fetchHealthConnectStatus();

        expect(summary.activeCalories, 300);
        expect(summary.steps, 6000);
        expect(summary.message, contains('步数读取失败'));
      },
    );

    test('both today reads failing returns a failed summary', () async {
      final adapter = _FakeHealthAdapter(
        sdkStatus: HealthConnectSdkStatus.sdkAvailable,
        granted: {HealthDataType.STEPS, HealthDataType.ACTIVE_ENERGY_BURNED},
        throwOnRead: {
          HealthDataType.STEPS,
          HealthDataType.ACTIVE_ENERGY_BURNED,
        },
      );
      final service = HealthService(
        db,
        adapter: adapter,
        permissionAdapter: _FakeHealthPermissionAdapter(),
      );

      final summary = await service.fetchHealthConnectStatus();

      expect(summary.access, HealthAccessState.failed);
      expect(summary.message, contains('读取 Health Connect 失败'));
    });
  });
}

class _FakeHealthAdapter implements HealthAdapter {
  _FakeHealthAdapter({
    required this.sdkStatus,
    required this.granted,
    this.points = const {},
    this.throwOnRead = const {},
    this.events,
  });

  final HealthConnectSdkStatus sdkStatus;
  final Set<HealthDataType> granted;
  final Map<HealthDataType, List<HealthDataPoint>> points;
  final Set<HealthDataType> throwOnRead;
  final List<String>? events;
  final List<List<HealthDataType>> readCalls = [];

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
  }) async {
    events?.add('health_connect_request');
    granted.addAll(types);
    return true;
  }

  @override
  Future<void> installHealthConnect() async {}

  @override
  Future<List<HealthDataPoint>> readPoints({
    required DateTime start,
    required DateTime end,
    required List<HealthDataType> types,
  }) async {
    readCalls.add([...types]);
    final failed = types.where(throwOnRead.contains).toList();
    if (failed.isNotEmpty) {
      throw StateError('read failed for ${failed.map((type) => type.name)}');
    }
    return [for (final type in types) ...?points[type]];
  }
}

class _FakeHealthPermissionAdapter implements HealthPermissionAdapter {
  _FakeHealthPermissionAdapter({
    this.granted = true,
    this.grantOnRequest = false,
    this.events,
  });

  bool granted;
  final bool grantOnRequest;
  final List<String>? events;
  int requestCount = 0;

  @override
  Future<bool> hasActivityRecognition() async => granted;

  @override
  Future<bool> requestActivityRecognition() async {
    requestCount++;
    events?.add('activity_recognition_request');
    if (grantOnRequest) granted = true;
    return granted;
  }
}

class _FakeNotificationHealthService extends NotificationHealthService {
  _FakeNotificationHealthService(this.now);

  final DateTime now;

  @override
  Future<NotificationHealthState> load() async {
    return NotificationHealthState(
      supported: true,
      accessGranted: true,
      items: const [],
      today: NotificationHealthSample(
        activeCalories: 280,
        steps: 7200,
        sourceLabel: '华为运动健康',
        sourcePackage: 'com.huawei.health',
        updatedAt: now,
      ),
    );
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

HealthDataPoint _numericPoint(HealthDataType type, double value, DateTime at) {
  return HealthDataPoint(
    uuid: '${type.name}-${at.millisecondsSinceEpoch}',
    value: NumericHealthValue(numericValue: value),
    type: type,
    unit: type == HealthDataType.STEPS
        ? HealthDataUnit.COUNT
        : HealthDataUnit.KILOCALORIE,
    dateFrom: at,
    dateTo: at,
    sourcePlatform: HealthPlatformType.googleHealthConnect,
    sourceDeviceId: 'test-device',
    sourceId: 'test-source',
    sourceName: 'test',
  );
}
