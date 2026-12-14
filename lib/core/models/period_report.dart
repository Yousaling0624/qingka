import '../db/app_database.dart';
import '../utils/dates.dart';
import '../utils/nutrition.dart';
import 'models.dart';

/// Calendar period covered by a period report.
enum ReportPeriod {
  week('周报', '本周'),
  month('月报', '本月');

  const ReportPeriod(this.title, this.label);

  final String title;
  final String label;
}

/// The meal that most often went over its share of the daily calorie target.
class MealOverLimit {
  const MealOverLimit({
    required this.mealType,
    required this.overLimitDays,
    required this.loggedDays,
    required this.avgCalories,
    required this.avgExcess,
    required this.budgetCalories,
    required this.targetRatio,
  });

  final String mealType;
  final int overLimitDays;
  final int loggedDays;
  final double avgCalories;

  /// Average calories above the meal budget on over-limit days.
  final double avgExcess;
  final double budgetCalories;
  final double targetRatio;

  String get label => mealTypeLabel(mealType);

  double get overLimitRate => loggedDays <= 0 ? 0 : overLimitDays / loggedDays;
}

/// Structured weekly / monthly summary shown on the trends page.
///
/// Pure aggregation so it can be unit-tested without a database. All
/// conclusions are deterministic and privacy-safe.
class PeriodReport {
  const PeriodReport({
    required this.period,
    required this.start,
    required this.end,
    required this.elapsedDays,
    required this.loggedDays,
    required this.avgIntake,
    required this.avgBurn,
    required this.avgDeficit,
    required this.plannedDeficit,
    required this.calorieTarget,
    required this.proteinTargetG,
    required this.proteinMetDays,
    required this.weightChangeKg,
    required this.weightChangePerWeekKg,
    required this.weightChangePctPerWeek,
    required this.weightDays,
    required this.overLimitMeal,
    required this.hasMealData,
    required this.safeMinCalories,
    required this.suggestions,
    required this.conclusion,
  });

  /// Share of the daily calorie target reserved for each meal. A meal is
  /// treated as over limit when its calories exceed this budget.
  static const mealTargetRatios = <String, double>{
    'breakfast': 0.25,
    'lunch': 0.35,
    'dinner': 0.30,
    'snack': 0.10,
  };

  factory PeriodReport.fromData({
    required ReportPeriod period,
    required DateTime now,
    required List<DaySummary> summaries,
    required List<WeightLog> weights,
    required double? calorieTarget,
    required double? proteinTargetG,
    required double plannedDeficit,
    required double safeMinCalories,
  }) {
    final today = startOfDay(now);
    final start = switch (period) {
      ReportPeriod.week => DateTime(
        today.year,
        today.month,
        today.day - (today.weekday - 1),
      ),
      ReportPeriod.month => DateTime(today.year, today.month, 1),
    };
    final elapsedDays =
        DateTime.utc(
          today.year,
          today.month,
          today.day,
        ).difference(DateTime.utc(start.year, start.month, start.day)).inDays +
        1;

    final periodSummaries =
        summaries
            .where(
              (summary) =>
                  !startOfDay(summary.day).isBefore(start) &&
                  !startOfDay(summary.day).isAfter(today),
            )
            .toList()
          ..sort((a, b) => a.day.compareTo(b.day));
    final logged = periodSummaries
        .where((summary) => summary.isLogged)
        .toList(growable: false);

    final avgIntake = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((summary) => summary.intake));
    final avgBurn = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((summary) => summary.burn));
    final avgDeficit = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((summary) => summary.deficit));

    final targetCalories = calorieTarget != null && calorieTarget > 0
        ? calorieTarget
        : null;
    final targetProtein = proteinTargetG != null && proteinTargetG > 0
        ? proteinTargetG
        : null;
    final proteinMetDays = targetProtein == null
        ? 0
        : logged.where((summary) => summary.proteinG >= targetProtein).length;

    // Weight change: two or more weights in the period use first → last.
    // With a single in-period weigh-in, compare against the latest weight
    // before the period so the change is still meaningful.
    final sortedWeights = [...weights]
      ..sort((a, b) => a.loggedAt.compareTo(b.loggedAt));
    final periodEnd = DateTime(today.year, today.month, today.day + 1);
    final inPeriod = sortedWeights
        .where(
          (weight) =>
              !weight.loggedAt.isBefore(start) &&
              weight.loggedAt.isBefore(periodEnd),
        )
        .toList(growable: false);
    WeightLog? firstWeight;
    WeightLog? lastWeight;
    if (inPeriod.length >= 2) {
      firstWeight = inPeriod.first;
      lastWeight = inPeriod.last;
    } else if (inPeriod.length == 1) {
      WeightLog? prior;
      for (final weight in sortedWeights) {
        if (!weight.loggedAt.isBefore(start)) break;
        prior = weight;
      }
      if (prior != null) {
        firstWeight = prior;
        lastWeight = inPeriod.single;
      }
    }
    double? weightChange;
    double? weeklyChange;
    double? weeklyPct;
    var weightDays = 0;
    if (firstWeight != null && lastWeight != null) {
      weightChange = lastWeight.weightKg - firstWeight.weightKg;
      weightDays = lastWeight.loggedAt
          .difference(firstWeight.loggedAt)
          .inDays
          .abs();
      if (weightDays > 0 && firstWeight.weightKg > 0) {
        weeklyChange = weightChange / weightDays * 7;
        weeklyPct = weeklyChange / firstWeight.weightKg * 100;
      }
    }

    MealOverLimit? overLimitMeal;
    final hasMealData = logged.any(
      (summary) =>
          summary.caloriesByMeal.values.any((calories) => calories > 0),
    );
    if (targetCalories != null && logged.isNotEmpty && hasMealData) {
      for (final entry in mealTargetRatios.entries) {
        final budget = targetCalories * entry.value;
        var overDays = 0;
        var totalCalories = 0.0;
        var excess = 0.0;
        for (final summary in logged) {
          final calories = summary.caloriesByMeal[entry.key] ?? 0;
          totalCalories += calories;
          if (calories > budget) {
            overDays++;
            excess += calories - budget;
          }
        }
        if (overDays == 0) continue;
        final candidate = MealOverLimit(
          mealType: entry.key,
          overLimitDays: overDays,
          loggedDays: logged.length,
          avgCalories: totalCalories / logged.length,
          avgExcess: excess / overDays,
          budgetCalories: budget,
          targetRatio: entry.value,
        );
        if (overLimitMeal == null ||
            candidate.overLimitDays > overLimitMeal.overLimitDays ||
            (candidate.overLimitDays == overLimitMeal.overLimitDays &&
                candidate.avgExcess > overLimitMeal.avgExcess)) {
          overLimitMeal = candidate;
        }
      }
    }

    final planned = plannedDeficit.isFinite && plannedDeficit > 0
        ? plannedDeficit
        : 0.0;
    final safeMin = safeMinCalories > 0
        ? safeMinCalories
        : NutritionMath.calorieFloor('female');
    final tooFast = weeklyPct != null && weeklyPct <= -1.0;

    final suggestions = _buildSuggestions(
      period: period,
      elapsedDays: elapsedDays,
      loggedDays: logged.length,
      avgIntake: avgIntake,
      avgDeficit: avgDeficit,
      plannedDeficit: planned,
      safeMinCalories: safeMin,
      targetProtein: targetProtein,
      proteinMetDays: proteinMetDays,
      overLimitMeal: overLimitMeal,
      weightChangeKg: weightChange,
      weeklyPct: weeklyPct,
      tooFast: tooFast,
    );

    return PeriodReport(
      period: period,
      start: start,
      end: today,
      elapsedDays: elapsedDays,
      loggedDays: logged.length,
      avgIntake: avgIntake,
      avgBurn: avgBurn,
      avgDeficit: avgDeficit,
      plannedDeficit: planned,
      calorieTarget: targetCalories,
      proteinTargetG: targetProtein,
      proteinMetDays: proteinMetDays,
      weightChangeKg: weightChange,
      weightChangePerWeekKg: weeklyChange,
      weightChangePctPerWeek: weeklyPct,
      weightDays: weightDays,
      overLimitMeal: overLimitMeal,
      hasMealData: hasMealData,
      safeMinCalories: safeMin,
      suggestions: List.unmodifiable(suggestions),
      conclusion: _buildConclusion(
        period: period,
        elapsedDays: elapsedDays,
        loggedDays: logged.length,
        avgDeficit: avgDeficit,
        targetProtein: targetProtein,
        proteinMetDays: proteinMetDays,
        weightChangeKg: weightChange,
        overLimitMeal: overLimitMeal,
        hasMealData: hasMealData,
        calorieTarget: targetCalories,
      ),
    );
  }

  final ReportPeriod period;
  final DateTime start;
  final DateTime end;
  final int elapsedDays;
  final int loggedDays;
  final double? avgIntake;
  final double? avgBurn;
  final double? avgDeficit;
  final double plannedDeficit;
  final double? calorieTarget;
  final double? proteinTargetG;
  final int proteinMetDays;
  final double? weightChangeKg;
  final double? weightChangePerWeekKg;
  final double? weightChangePctPerWeek;
  final int weightDays;
  final MealOverLimit? overLimitMeal;
  final bool hasMealData;
  final double safeMinCalories;
  final List<String> suggestions;
  final String conclusion;

  bool get hasEnoughData => loggedDays >= 3;

  bool get tooFastWeightLoss =>
      weightChangePctPerWeek != null && weightChangePctPerWeek! <= -1.0;

  String get dateRangeLabel =>
      '${formatShortDate(start)}–${formatShortDate(end)}';

  static String _buildConclusion({
    required ReportPeriod period,
    required int elapsedDays,
    required int loggedDays,
    required double? avgDeficit,
    required double? targetProtein,
    required int proteinMetDays,
    required double? weightChangeKg,
    required MealOverLimit? overLimitMeal,
    required bool hasMealData,
    required double? calorieTarget,
  }) {
    if (loggedDays == 0 || avgDeficit == null) {
      return '${period.label}还没有饮食记录，先记录一餐，总结会自动生成。';
    }
    final deficitPhrase = avgDeficit >= 0
        ? '平均缺口 ${avgDeficit.round()} kcal/天'
        : '摄入比消耗高 ${(-avgDeficit).round()} kcal/天';
    final parts = <String>['记录了 $loggedDays/$elapsedDays 天，$deficitPhrase'];
    if (weightChangeKg != null) {
      if (weightChangeKg.abs() < 0.05) {
        parts.add('体重基本持平');
      } else {
        final direction = weightChangeKg < 0 ? '下降' : '上升';
        parts.add('体重$direction ${weightChangeKg.abs().toStringAsFixed(1)} kg');
      }
    }
    if (targetProtein != null) {
      parts.add('蛋白质达标 $proteinMetDays/$loggedDays 天');
    }
    if (overLimitMeal != null) {
      parts.add(
        '${overLimitMeal.label}最容易超标（${overLimitMeal.overLimitDays} 天）',
      );
    } else if (hasMealData && calorieTarget != null) {
      parts.add('各餐基本在目标分配内');
    }
    return '${period.label}${parts.join('，')}。';
  }

  static List<String> _buildSuggestions({
    required ReportPeriod period,
    required int elapsedDays,
    required int loggedDays,
    required double? avgIntake,
    required double? avgDeficit,
    required double plannedDeficit,
    required double safeMinCalories,
    required double? targetProtein,
    required int proteinMetDays,
    required MealOverLimit? overLimitMeal,
    required double? weightChangeKg,
    required double? weeklyPct,
    required bool tooFast,
  }) {
    final label = period.label;
    if (loggedDays == 0 || avgIntake == null || avgDeficit == null) {
      return ['先记录一餐，$label总结和下阶段建议会自动更新。'];
    }
    if (loggedDays < 3) {
      return ['$label还只记录了 $loggedDays 天，先连续记录 3 天再下结论；明天从最容易坚持的一餐开始。'];
    }

    final suggestions = <String>[];
    final lowIntake = avgIntake < safeMinCalories;
    if (lowIntake) {
      suggestions.add(
        '平均摄入 ${avgIntake.round()} kcal，低于安全下限；'
        '先把每天吃到 ${safeMinCalories.round()} kcal 以上，再谈缺口。',
      );
    }
    if (tooFast) {
      suggestions.add(
        '体重下降约 ${weeklyPct!.abs().toStringAsFixed(1)}%/周，偏快；'
        '把计划缺口调小一些，优先保证蛋白质和睡眠。',
      );
    }
    var overMentioned = false;
    if (!lowIntake && !tooFast) {
      if (avgDeficit < 0) {
        if (overLimitMeal != null) {
          overMentioned = true;
          suggestions.add(
            '平均摄入比消耗高 ${(-avgDeficit).round()} kcal，'
            '${overLimitMeal.label}最容易超标（${overLimitMeal.overLimitDays} 天超出，'
            '平均多 ${overLimitMeal.avgExcess.round()} kcal），'
            '先把这一餐主食减 1/3 或换小份。',
          );
        } else {
          suggestions.add(
            '平均摄入比消耗高 ${(-avgDeficit).round()} kcal，'
            '先把晚餐份量或含糖饮料调整一处，不用大幅节食。',
          );
        }
      } else if (plannedDeficit > 0 && avgDeficit + 100 < plannedDeficit) {
        suggestions.add(
          '实际缺口比计划少约 ${(plannedDeficit - avgDeficit).round()} kcal，'
          '可以每天多走 10–15 分钟，或主食减一小口。',
        );
      } else if (plannedDeficit > 0 && avgDeficit > plannedDeficit + 300) {
        suggestions.add(
          '实际缺口比计划大 ${(avgDeficit - plannedDeficit).round()} kcal，'
          '适当加一点主食或蛋白质，避免掉得太快。',
        );
      }
    }
    if (overLimitMeal != null && !overMentioned) {
      suggestions.add(
        '$label最容易超标的是${overLimitMeal.label}'
        '（${overLimitMeal.overLimitDays}/${overLimitMeal.loggedDays} 天超出目标分配，'
        '平均多 ${overLimitMeal.avgExcess.round()} kcal），'
        '下一阶段先把这一餐控制在 ${overLimitMeal.budgetCalories.round()} kcal 以内。',
      );
    }
    if (targetProtein != null && proteinMetDays < loggedDays) {
      if (proteinMetDays * 2 < loggedDays) {
        suggestions.add(
          '蛋白质达标 $proteinMetDays/$loggedDays 天；'
          '早餐加 1 个鸡蛋或 1 杯无糖豆浆，午晚餐各补一掌瘦肉、鱼或豆腐。',
        );
      } else {
        suggestions.add(
          '蛋白质达标 $proteinMetDays/$loggedDays 天，只差一点；'
          '加餐换成希腊酸奶或一杯牛奶就能补齐。',
        );
      }
    }
    if (loggedDays < elapsedDays) {
      suggestions.add(
        '$label还有 ${elapsedDays - loggedDays} 天没有记录，'
        '先补上最容易漏的那一餐，下阶段总结会更准。',
      );
    }
    if (weightChangeKg == null) {
      suggestions.add('每周固定同一时间称重 1–2 次，体重变化会更清楚。');
    }
    if (suggestions.isEmpty) {
      final proteinOk = targetProtein == null || proteinMetDays == loggedDays;
      suggestions.add(
        proteinOk
            ? '保持现在的记录节奏，下一阶段继续保证蛋白质和蔬菜，再微调份量。'
            : '保持记录节奏，下一阶段把蛋白质补到目标，再把最容易超标的一餐往前挪一点。',
      );
    }
    return suggestions.take(3).toList(growable: false);
  }
}
