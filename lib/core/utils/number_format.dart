/// Shared number formatting and portion validation.
///
/// Nutrition is stored as `double` end to end. These helpers only round for
/// display and for prefilled editors; they never quantise a value that is
/// written back to the database. Editors keep up to [editableDecimals]
/// decimals and saving uses the parsed text, so 1.5 → 1.5 rather than 2.
library;

const double minPortionGrams = 0.1;
const double maxPortionGrams = 3000.0;

/// Human-readable nutrition value: at most [maxDecimals] decimals, with
/// trailing zeros removed. Integers stay integers ("147", not "147.0").
String formatNutrient(num value, {int maxDecimals = 1}) {
  if (value.isNaN || value.isInfinite) return '—';
  if (maxDecimals <= 0) return value.round().toString();
  final fixed = value.toStringAsFixed(maxDecimals);
  final trimmed = fixed
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
  // Avoid showing "-0" for tiny negative round-off.
  return trimmed == '-0' ? '0' : trimmed;
}

/// Value used to prefill an editable field. Unlike [formatNutrient] this keeps
/// enough decimals that opening and saving an entry does not quantise it.
String formatEditableNumber(num value, {int maxDecimals = 4}) {
  if (value.isNaN || value.isInfinite) return '';
  if (maxDecimals <= 0) return value.round().toString();
  final fixed = value.toStringAsFixed(maxDecimals);
  final trimmed = fixed
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
  return trimmed == '-0' ? '0' : trimmed;
}

/// Portion text for a meal row: "1.5个 · 75 g" when a unit was used, or
/// "75 g" for a gram-only entry.
String formatPortion({
  required double grams,
  String unitLabel = '',
  double? unitAmount,
}) {
  final gramsText = '${formatNutrient(grams, maxDecimals: 1)} g';
  final label = unitLabel.trim();
  final amount = unitAmount;
  if (label.isEmpty || amount == null || amount <= 0) return gramsText;
  return '${formatNutrient(amount, maxDecimals: 2)}$label · $gramsText';
}

/// Parses a user-entered number. Returns null for empty or invalid text;
/// callers must show an error instead of silently substituting a default.
double? parseInputNumber(String raw) {
  final text = raw.trim().replaceAll(',', '');
  if (text.isEmpty) return null;
  final value = double.tryParse(text);
  if (value == null || !value.isFinite) return null;
  return value;
}

/// Validation message for a gram amount, or null when valid.
String? validatePortionGrams(double? grams) {
  if (grams == null) return '请输入份量';
  if (!grams.isFinite || grams <= 0) return '份量需大于 0';
  if (grams < minPortionGrams) {
    return '份量至少 ${formatNutrient(minPortionGrams)}g';
  }
  if (grams > maxPortionGrams) {
    return '份量不能超过 ${formatNutrient(maxPortionGrams)}g';
  }
  return null;
}

/// Validation message for grams per one household unit (e.g. 1 碗 = 300 g).
String? validateUnitGrams(double? value) {
  if (value == null) return '请输入每单位克重';
  if (!value.isFinite || value < minPortionGrams) {
    return '每单位克重至少 ${formatNutrient(minPortionGrams)}g';
  }
  if (value > maxPortionGrams) {
    return '每单位克重不能超过 ${formatNutrient(maxPortionGrams)}g';
  }
  return null;
}

/// Validation message for a nutrient value, or null when valid.
String? validateNutrient(
  double? value, {
  String label = '营养值',
  double max = 100000,
}) {
  if (value == null) return '请输入$label';
  if (!value.isFinite || value < 0) return '$label不能小于 0';
  if (value > max) return '$label不能超过 ${formatNutrient(max)}';
  return null;
}

/// Normalises an amount for display in a unit selector. Used when switching
/// units and the converted quantity is not a round number.
String formatUnitAmount(double amount) =>
    formatNutrient(amount, maxDecimals: 2);
