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

  /// Intake budget after the planned deficit and the safety floor.
  double get calorieBudget => NutritionMath.calorieBudget(
    tdee: burn,
    deficit: plannedDeficit,
    sex: sex,
  );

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

  static int ageFromBirthYear(int birthYear) => DateTime.now().year - birthYear;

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

  static int safeCalorieTarget({
    required double tdee,
    required double deficit,
    required String sex,
  }) {
    return calorieBudget(tdee: tdee, deficit: deficit, sex: sex).round();
  }

  /// Absolute daily intake floor used by the plan and by AI advice.
  static double calorieFloor(String sex) => sex == 'male' ? 1500.0 : 1200.0;

  /// Daily intake budget = expenditure - planned deficit.
  ///
  /// A zero/absent deficit returns expenditure unchanged, which keeps the old
  /// "burn - intake" behavior. With a positive deficit the result is capped at
  /// the sex-specific absolute floor; it may sit below BMR on a zero-activity
  /// day, because the user's plan explicitly asks for a deficit and the app
  /// shows the planned number instead of silently hiding it.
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

  /// Stricter floor for generated advice: never suggest eating below BMR or
  /// the absolute floor, whichever is higher.
  static double safeMinIntake({required double bmr, required String sex}) =>
      math.max(bmr, calorieFloor(sex));

  static MacroTargets macrosFor({
    required int calories,
    required double weightKg,
  }) {
    final protein = 1.6 * weightKg;
    var fat = 0.8 * weightKg;
    var carbs = (calories - protein * 4 - fat * 9) / 4;
    if (carbs < 0) {
      carbs = 0;
      fat = math.max(0, (calories - protein * 4) / 9);
    }
    return MacroTargets(
      calories: calories,
      proteinG: protein,
      fatG: fat,
      carbsG: carbs,
      sodiumMg: 2000,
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
