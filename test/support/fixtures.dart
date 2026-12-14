import 'package:qingka/core/db/app_database.dart';

final testDateTime = DateTime(2026, 1, 15, 12, 30);

Profile makeProfile({
  int id = 1,
  String sex = 'male',
  int birthYear = 1996,
  double heightCm = 175,
  double weightKg = 75,
  double goalWeightKg = 65,
  String activityLevel = 'moderate',
  double weeklyRateKg = -0.5,
  bool onboardingDone = true,
  DateTime? createdAt,
  DateTime? updatedAt,
}) {
  return Profile(
    id: id,
    sex: sex,
    birthYear: birthYear,
    heightCm: heightCm,
    weightKg: weightKg,
    goalWeightKg: goalWeightKg,
    activityLevel: activityLevel,
    weeklyRateKg: weeklyRateKg,
    onboardingDone: onboardingDone,
    createdAt: createdAt ?? testDateTime,
    updatedAt: updatedAt ?? testDateTime,
  );
}

Target makeTarget({
  int id = 1,
  int calories = 1800,
  double proteinG = 120,
  double fatG = 60,
  double carbsG = 195,
  int sodiumMg = 2000,
  bool manual = false,
}) {
  return Target(
    id: id,
    calories: calories,
    proteinG: proteinG,
    fatG: fatG,
    carbsG: carbsG,
    sodiumMg: sodiumMg,
    manual: manual,
    effectiveFrom: testDateTime,
    updatedAt: testDateTime,
  );
}

Food makeFood({
  String id = 'food-1',
  String name = '米饭',
  String pinyin = 'mifan',
  String category = '主食',
  double caloriesPer100g = 116,
  double proteinPer100g = 2.6,
  double fatPer100g = 0.3,
  double carbsPer100g = 25.9,
  double sodiumPer100g = 2,
  double defaultPortionGrams = 150,
  String portionLabel = '1 碗',
  String unitsJson = '[]',
  String source = 'curated',
  bool isCustom = false,
}) {
  return Food(
    id: id,
    name: name,
    pinyin: pinyin,
    category: category,
    caloriesPer100g: caloriesPer100g,
    proteinPer100g: proteinPer100g,
    fatPer100g: fatPer100g,
    carbsPer100g: carbsPer100g,
    sodiumPer100g: sodiumPer100g,
    defaultPortionGrams: defaultPortionGrams,
    portionLabel: portionLabel,
    unitsJson: unitsJson,
    source: source,
    isCustom: isCustom,
    createdAt: testDateTime,
    updatedAt: testDateTime,
  );
}

MealEntry makeMealEntry({
  String id = 'entry-1',
  DateTime? eatenAt,
  String mealType = 'lunch',
  String? foodId = 'food-1',
  String name = '米饭',
  double grams = 150,
  String unitLabel = '',
  double? unitGrams,
  double? unitAmount,
  double calories = 174,
  double proteinG = 3.9,
  double fatG = 0.45,
  double carbsG = 38.85,
  double sodiumMg = 3,
  String? photoPath,
  double? aiConfidence,
  DateTime? createdAt,
  DateTime? updatedAt,
}) {
  return MealEntry(
    id: id,
    eatenAt: eatenAt ?? testDateTime,
    mealType: mealType,
    foodId: foodId,
    name: name,
    grams: grams,
    unitLabel: unitLabel,
    unitGrams: unitGrams,
    unitAmount: unitAmount,
    calories: calories,
    proteinG: proteinG,
    fatG: fatG,
    carbsG: carbsG,
    sodiumMg: sodiumMg,
    photoPath: photoPath,
    aiConfidence: aiConfidence,
    createdAt: createdAt ?? testDateTime,
    updatedAt: updatedAt ?? testDateTime,
  );
}

WeightLog makeWeightLog({String id = 'weight-1', double weightKg = 75}) {
  return WeightLog(
    id: id,
    weightKg: weightKg,
    loggedAt: testDateTime,
    note: '',
    createdAt: testDateTime,
  );
}

HealthSample makeHealthSample() {
  return HealthSample(
    day: DateTime(2026, 1, 15),
    activeCalories: 320,
    totalCalories: 320,
    steps: 6400,
    source: 'demo',
    updatedAt: testDateTime,
  );
}

AppSetting makeSetting({
  String key = 'ui.reduceGlass',
  String value = 'false',
}) {
  return AppSetting(key: key, value: value);
}

FastingSession makeFastingSession({String id = 'fasting-1'}) {
  return FastingSession(
    id: id,
    startAt: testDateTime,
    endAt: testDateTime.add(const Duration(hours: 16)),
    targetHours: 16,
    createdAt: testDateTime,
  );
}

Recipe makeRecipe({
  String id = 'recipe-1',
  String name = '番茄炒蛋',
  String description = '家常做法',
  int servings = 2,
  double caloriesPerServing = 180,
  double proteinPerServing = 10,
  double fatPerServing = 12,
  double carbsPerServing = 8,
  double sodiumPerServing = 400,
  String source = 'custom',
}) {
  return Recipe(
    id: id,
    name: name,
    description: description,
    servings: servings,
    caloriesPerServing: caloriesPerServing,
    proteinPerServing: proteinPerServing,
    fatPerServing: fatPerServing,
    carbsPerServing: carbsPerServing,
    sodiumPerServing: sodiumPerServing,
    source: source,
    createdAt: testDateTime,
    updatedAt: testDateTime,
  );
}

RecipeIngredient makeRecipeIngredient({
  String id = 'ingredient-1',
  String recipeId = 'recipe-1',
  String? foodId = 'food-1',
  String name = '番茄',
  double grams = 300,
  double calories = 54,
  double proteinG = 2.7,
  double fatG = 0.6,
  double carbsG = 11.4,
  double sodiumMg = 15,
  int sortOrder = 0,
}) {
  return RecipeIngredient(
    id: id,
    recipeId: recipeId,
    foodId: foodId,
    name: name,
    grams: grams,
    calories: calories,
    proteinG: proteinG,
    fatG: fatG,
    carbsG: carbsG,
    sodiumMg: sodiumMg,
    sortOrder: sortOrder,
    createdAt: testDateTime,
  );
}
