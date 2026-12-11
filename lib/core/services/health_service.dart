import 'package:drift/drift.dart' show Value;
import 'package:health/health.dart';

import '../db/app_database.dart';
import '../models/models.dart';
import '../utils/dates.dart';
import '../utils/nutrition.dart';

class HealthService {
  HealthService(this.db);

  final AppDatabase db;
  final Health _health = Health();
  bool _configured = false;

  Future<void> _ensureConfigured() async {
    if (_configured) return;
    await _health.configure();
    _configured = true;
  }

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

    try {
      await _ensureConfigured();
      final types = [
        HealthDataType.ACTIVE_ENERGY_BURNED,
        HealthDataType.STEPS,
      ];
      final granted = await _health.requestAuthorization(
        types,
        permissions: [HealthDataAccess.READ, HealthDataAccess.READ],
      );
      if (!granted) {
        return _demoSummary(source: '演示数据（未授权）');
      }
      final now = DateTime.now();
      final points = await _health.getHealthDataFromTypes(
        startTime: today,
        endTime: now,
        types: types,
      );
      var active = 0.0;
      var steps = 0;
      for (final point in points) {
        final value = point.value;
        if (value is! NumericHealthValue) continue;
        if (point.type == HealthDataType.ACTIVE_ENERGY_BURNED) {
          active += value.numericValue.toDouble();
        } else if (point.type == HealthDataType.STEPS) {
          steps += value.numericValue.toInt();
        }
      }
      final summary = HealthSummary(
        activeCalories: active,
        steps: steps,
        source: 'Health Connect',
        updatedAt: now,
      );
      await db.upsertHealthSample(
        HealthSamplesCompanion.insert(
          day: today,
          source: 'health_connect',
          activeCalories: Value(active),
          totalCalories: Value(active),
          steps: Value(steps),
        ),
      );
      return summary;
    } catch (_) {
      final cached = await db.getHealthSample(today);
      if (cached != null) {
        return HealthSummary(
          activeCalories: cached.activeCalories,
          steps: cached.steps,
          source: cached.source,
          updatedAt: cached.updatedAt,
          stale: true,
        );
      }
      return _demoSummary(source: '演示数据（健康数据不可用）');
    }
  }

  Future<double> sevenDayAverageActiveCalories() async {
    final end = startOfDay(DateTime.now()).add(const Duration(days: 1));
    final start = end.subtract(const Duration(days: 7));
    final samples = await db.getHealthSamplesBetween(start, end);
    final values = samples
        .where((s) => s.activeCalories > 0)
        .map((s) => s.activeCalories)
        .toList();
    return NutritionMath.average(values);
  }

  HealthSummary _demoSummary({String source = '演示数据'}) {
    final now = DateTime.now();
    final dayFraction = ((now.hour * 60 + now.minute) / (24 * 60))
        .clamp(0.15, 1.0);
    final baseActive = 380 + (now.day % 7) * 22;
    final active = baseActive * dayFraction;
    final steps = (7000 + (now.day % 5) * 900) * dayFraction;
    return HealthSummary(
      activeCalories: active,
      steps: steps.round(),
      source: source,
      updatedAt: now,
    );
  }
}
