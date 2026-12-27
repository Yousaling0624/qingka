/// Canonical food categories shared by storage, AI parsing and model prompts.
abstract final class FoodCategories {
  static const staple = '主食';
  static const protein = '肉蛋';
  static const seafood = '水产';
  static const vegetable = '蔬菜';
  static const fruit = '水果';
  static const soyDairy = '豆奶';
  static const dish = '菜品';
  static const combo = '套餐';
  static const soupPorridge = '汤粥';
  static const snack = '零食';
  static const drink = '饮品';
  static const seasoning = '调味';

  static const defaultCategory = dish;

  static const values = <String>[
    staple,
    protein,
    seafood,
    vegetable,
    fruit,
    soyDairy,
    dish,
    combo,
    soupPorridge,
    snack,
    drink,
    seasoning,
  ];

  static final Set<String> allowed = Set.unmodifiable(values);

  /// Slash-separated list embedded in every model prompt.
  static String get promptChoices => values.join('/');

  static String normalize(String? category) {
    final value = category?.trim() ?? '';
    return allowed.contains(value) ? value : defaultCategory;
  }

  /// Keeps a missing category missing while normalizing an explicit value.
  static String? normalizeOrNull(String? category) {
    final value = category?.trim() ?? '';
    if (value.isEmpty) return null;
    return normalize(value);
  }
}
