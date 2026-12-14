import '../db/app_database.dart';
import '../utils/dates.dart';
import '../utils/nutrition.dart';
import 'models.dart';

/// Structured, privacy-safe snapshot used by both the local fallback and the
/// AI advice prompt. Contains aggregates only, never profile identity fields.
class TrendSummary {
  const TrendSummary({
    required this.rangeDays,
    required this.loggedDays,
    required this.avgIntake,
    required this.avgBurn,
    required this.avgDeficit,
    required this.plannedDeficit,
    required this.proteinPct,
    required this.fatPct,
    required this.carbsPct,
    required this.weightChangeKg,
    required this.weightChangePerWeekKg,
    required this.weightChangePctPerWeek,
    required this.bmr,
    required this.safeMinCalories,
    required this.dayKey,
  });

  factory TrendSummary.fromData({
    required int rangeDays,
    required List<DaySummary> summaries,
    required List<WeightLog> weights,
    required Profile? profile,
    required double plannedDeficit,
    required DateTime now,
  }) {
    final logged = summaries.where((summary) => summary.isLogged).toList();
    final avgIntake = logged.isEmpty
        ? 0.0
        : NutritionMath.average(logged.map((summary) => summary.intake));
    final avgBurn = logged.isEmpty
        ? 0.0
        : NutritionMath.average(logged.map((summary) => summary.burn));
    final avgDeficit = logged.isEmpty
        ? 0.0
        : NutritionMath.average(logged.map((summary) => summary.deficit));

    var protein = 0.0;
    var fat = 0.0;
    var carbs = 0.0;
    for (final summary in logged) {
      protein += summary.proteinG;
      fat += summary.fatG;
      carbs += summary.carbsG;
    }
    final macroCalories = protein * 4 + fat * 9 + carbs * 4;
    final proteinPct = macroCalories <= 0
        ? 0.0
        : protein * 4 / macroCalories * 100;
    final fatPct = macroCalories <= 0 ? 0.0 : fat * 9 / macroCalories * 100;
    final carbsPct = macroCalories <= 0 ? 0.0 : carbs * 4 / macroCalories * 100;

    final bmr = profile == null
        ? 0.0
        : NutritionMath.bmr(
            sex: profile.sex,
            weightKg: profile.weightKg,
            heightCm: profile.heightCm,
            age: NutritionMath.ageFromBirthYear(profile.birthYear),
          );
    final safeMin = profile == null
        ? NutritionMath.calorieFloor('female')
        : NutritionMath.calorieFloor(profile.sex);

    final sortedWeights = [...weights]
      ..sort((a, b) => a.loggedAt.compareTo(b.loggedAt));
    double? weightChange;
    double? weeklyChange;
    double? weeklyPct;
    if (sortedWeights.length >= 2) {
      final first = sortedWeights.first;
      final last = sortedWeights.last;
      final days = last.loggedAt.difference(first.loggedAt).inDays.abs();
      if (days > 0 && first.weightKg > 0) {
        weightChange = last.weightKg - first.weightKg;
        weeklyChange = weightChange / days * 7;
        weeklyPct = weeklyChange / first.weightKg * 100;
      }
    }

    return TrendSummary(
      rangeDays: rangeDays,
      loggedDays: logged.length,
      avgIntake: avgIntake,
      avgBurn: avgBurn,
      avgDeficit: avgDeficit,
      plannedDeficit: plannedDeficit.isFinite && plannedDeficit > 0
          ? plannedDeficit
          : 0,
      proteinPct: proteinPct,
      fatPct: fatPct,
      carbsPct: carbsPct,
      weightChangeKg: weightChange,
      weightChangePerWeekKg: weeklyChange,
      weightChangePctPerWeek: weeklyPct,
      bmr: bmr,
      safeMinCalories: safeMin,
      dayKey: dateKey(now),
    );
  }

  final int rangeDays;
  final int loggedDays;
  final double avgIntake;
  final double avgBurn;
  final double avgDeficit;
  final double plannedDeficit;
  final double proteinPct;
  final double fatPct;
  final double carbsPct;
  final double? weightChangeKg;
  final double? weightChangePerWeekKg;
  final double? weightChangePctPerWeek;
  final double bmr;

  /// Hard floor for generated advice: the 1200/1500 kcal absolute floor.
  /// BMR is not a floor; intake may be below it when activity covers the rest
  /// of the deficit.
  final double safeMinCalories;

  /// Local calendar day the summary was built for.
  final String dayKey;

  bool get hasEnoughData => loggedDays >= 3;

  bool get hasMacroData => proteinPct > 0 || fatPct > 0 || carbsPct > 0;

  double get loggingRate => rangeDays <= 0 ? 0 : loggedDays / rangeDays;

  /// Losing more than 1% of body weight per week is a signal to slow down.
  bool get tooFastWeightLoss =>
      weightChangePctPerWeek != null && weightChangePctPerWeek! <= -1.0;

  /// Changes whenever the rounded data changes, so a same-day cache is only
  /// reused while the underlying trend is unchanged.
  String get dataKey => [
    rangeDays,
    loggedDays,
    avgIntake.toStringAsFixed(1),
    avgBurn.toStringAsFixed(1),
    avgDeficit.toStringAsFixed(1),
    plannedDeficit.toStringAsFixed(1),
    proteinPct.toStringAsFixed(1),
    fatPct.toStringAsFixed(1),
    carbsPct.toStringAsFixed(1),
    weightChangeKg?.toStringAsFixed(2) ?? '-',
    weightChangePerWeekKg?.toStringAsFixed(2) ?? '-',
    weightChangePctPerWeek?.toStringAsFixed(2) ?? '-',
    bmr.toStringAsFixed(1),
    safeMinCalories.toStringAsFixed(1),
  ].join('|');

  Map<String, dynamic> toAiPayload() => {
    'range_days': rangeDays,
    'logged_days': loggedDays,
    'avg_intake': avgIntake.round(),
    'avg_burn': avgBurn.round(),
    'avg_deficit': avgDeficit.round(),
    'planned_deficit': plannedDeficit.round(),
    'protein_pct': proteinPct.round(),
    'fat_pct': fatPct.round(),
    'carbs_pct': carbsPct.round(),
    'weight_change_kg': _oneDecimal(weightChangeKg),
    'weight_change_per_week_kg': _twoDecimals(weightChangePerWeekKg),
    'weight_change_pct_per_week': _oneDecimal(weightChangePctPerWeek),
    'bmr': bmr.round(),
    'safe_min_calories': safeMinCalories.round(),
    'too_fast': tooFastWeightLoss,
  };

  static double? _oneDecimal(double? value) =>
      value == null ? null : (value * 10).roundToDouble() / 10;

  static double? _twoDecimals(double? value) =>
      value == null ? null : (value * 100).roundToDouble() / 100;
}

class TrendAdvice {
  const TrendAdvice({
    required this.encouragement,
    required this.observation,
    required this.suggestions,
    required this.insufficientData,
    this.fromAi = false,
  });

  final String encouragement;
  final String observation;
  final List<String> suggestions;
  final bool insufficientData;
  final bool fromAi;
}

class TrendAdviceState {
  const TrendAdviceState({
    required this.advice,
    this.loading = false,
    this.error,
  });

  final TrendAdvice advice;
  final bool loading;
  final String? error;
}
