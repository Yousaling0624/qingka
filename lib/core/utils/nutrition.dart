import 'dart:math' as math;

class MacroTargets {
  const MacroTargets({
    required this.calories,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.sodiumMg,
  });

  final int calories;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final int sodiumMg;
}

/// One day's calorie math, shared by the home card, trends and recommendations.
///
/// The "还可吃" number is deliberately based on expenditure
/// (`bmr + active`) minus the user's planned deficit, not on the stored
/// `Targets.calories` row: the stored row is a snapshot and can be stale or
/// clamped, while expenditure and the plan are the numbers the user is
/// actually eating against today.
class DailyEnergyBudget {
  const DailyEnergyBudget({
    required this.bmr,
    required this.activeCalories,
    required this.plannedDeficit,
    required this.intake,
    required this.sex,
  });

  final double bmr;
  final double activeCalories;
  final double plannedDeficit;
  final double intake;
  final String sex;

  /// Total daily expenditure (BMR + active calories).
  double get burn => bmr + activeCalories;

  /// Intake budget after the planned deficit and the absolute safety floor.
  double get calorieBudget => NutritionMath.calorieBudget(
    tdee: burn,
    deficit: plannedDeficit,
    sex: sex,
  );

  /// True when the sex-specific absolute floor raised the budget above
  /// expenditure minus the planned deficit.
  bool get floorApplied =>
      plannedDeficit > 0 && calorieBudget > burn - plannedDeficit;

  /// Positive means the user can still eat this much; negative means over.
  double get remainingCalories => calorieBudget - intake;

  bool get isOver => remainingCalories < 0;

  double get overCalories => isOver ? -remainingCalories : 0;

  /// Actual deficit for the day (expenditure - intake), independent of plan.
  double get actualDeficit => burn - intake;

  bool get hasPlannedDeficit => plannedDeficit > 0;
}

class NutritionMath {
  static const defaultPlannedDeficit = 500.0;

  static int ageFromBirthYear(int birthYear, {DateTime? now}) =>
      (now ?? DateTime.now()).year - birthYear;

  static double bmr({
    required String sex,
    required double weightKg,
    required double heightCm,
    required int age,
  }) {
    final base = 10 * weightKg + 6.25 * heightCm - 5 * age;
    return sex == 'male' ? base + 5 : base - 161;
  }

  static double estimatedActiveCalories(String activityLevel) {
    return switch (activityLevel) {
      'sedentary' => 200,
      'light' => 300,
      'moderate' => 450,
      'active' => 600,
      _ => 300,
    };
  }

  /// weeklyRateKg is negative for weight loss.
  static double dailyDeficitFromWeeklyRate(double weeklyRateKg) =>
      (weeklyRateKg.abs() * 7700) / 7;

  /// Inverse of [dailyDeficitFromWeeklyRate]; negative for weight loss.
  static double weeklyRateFromDailyDeficit(double dailyDeficit) =>
      -(dailyDeficit.abs() * 7) / 7700;

  static int safeCalorieTarget({
    required double tdee,
    required double deficit,
    required String sex,
  }) {
    return calorieBudget(tdee: tdee, deficit: deficit, sex: sex).round();
  }

  /// Absolute daily intake floor used by the plan and by AI advice.
  static double calorieFloor(String sex) => sex == 'male' ? 1500.0 : 1200.0;

  /// Daily intake budget = expenditure - planned deficit, never below the
  /// sex-specific absolute floor.
  ///
  /// A zero/absent deficit returns expenditure unchanged, which keeps the old
  /// "burn - intake" behavior. With a positive deficit the result is capped at
  /// [calorieFloor] only; intake may go below BMR, with the deficit then coming
  /// from both food and activity.
  static double calorieBudget({
    required double tdee,
    required double deficit,
    required String sex,
  }) {
    final planned = deficit.isFinite && deficit > 0 ? deficit : 0.0;
    final target = tdee - planned;
    if (planned == 0) return target;
    return math.max(calorieFloor(sex), target);
  }

  /// Target grams of carbs kept free when calories are tight.
  ///
  /// Protein and fat targets scale with body weight, so at a low calorie
  /// target they can consume the whole budget and leave one or two grams of
  /// carbs. When that happens, fat is reduced first (to 0.6 g/kg), then
  /// protein (to 1.2 g/kg), so the plan keeps a usable carb floor instead of
  /// producing a mathematically valid but nonsensical split.
  static const minCarbsG = 100.0;

  static MacroTargets macrosFor({
    required int calories,
    required double weightKg,
  }) {
    final safeWeight = weightKg.isFinite && weightKg > 0 ? weightKg : 0.0;
    final safeCalories = calories.toDouble();
    var protein = 1.6 * safeWeight;
    var fat = 0.8 * safeWeight;

    final carbFloor = math.min(minCarbsG, math.max(0.0, safeCalories / 4));
    var excess = protein * 4 + fat * 9 + carbFloor * 4 - safeCalories;
    if (excess > 0) {
      final fatFloor = 0.6 * safeWeight;
      final fatCut = math.min(excess, math.max(0.0, (fat - fatFloor) * 9));
      fat -= fatCut / 9;
      excess -= fatCut;
    }
    if (excess > 0) {
      final proteinFloor = 1.2 * safeWeight;
      final proteinCut = math.min(
        excess,
        math.max(0.0, (protein - proteinFloor) * 4),
      );
      protein -= proteinCut / 4;
    }

    var carbs = (safeCalories - protein * 4 - fat * 9) / 4;
    if (carbs < 0) {
      carbs = 0;
      fat = math.max(0, (safeCalories - protein * 4) / 9);
    }
    return MacroTargets(
      calories: calories,
      proteinG: protein,
      fatG: fat,
      carbsG: carbs,
      sodiumMg: 2000,
    );
  }

  /// Scales a macro split to [calories], keeping the same protein/fat/carb
  /// ratio. Used so the displayed target and the AI/plan allocation always
  /// describe the same calorie budget.
  static MacroTargets scaleMacros(MacroTargets targets, int calories) {
    if (calories <= 0 ||
        targets.calories <= 0 ||
        targets.calories == calories) {
      return targets;
    }
    final factor = calories / targets.calories;
    return MacroTargets(
      calories: calories,
      proteinG: targets.proteinG * factor,
      fatG: targets.fatG * factor,
      carbsG: targets.carbsG * factor,
      sodiumMg: targets.sodiumMg,
    );
  }

  static double deficit({required double burn, required double intake}) =>
      burn - intake;

  static double average(Iterable<double> values) {
    final list = values.toList();
    if (list.isEmpty) return 0;
    return list.reduce((a, b) => a + b) / list.length;
  }

  static double clamp(double value, double min, double max) =>
      value < min ? min : (value > max ? max : value);
}
