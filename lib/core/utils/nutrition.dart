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

class NutritionMath {
  static int ageFromBirthYear(int birthYear) =>
      DateTime.now().year - birthYear;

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
    required double bmr,
    required String sex,
  }) {
    final floor = sex == 'male' ? 1500.0 : 1200.0;
    final minTarget = math.max(bmr, floor);
    final target = tdee - deficit;
    return (target < minTarget ? minTarget : target).round();
  }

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
