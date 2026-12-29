import 'dart:convert';

/// A serving unit for a food, e.g. 1 个 = 50 g.
///
/// Units are stored as a small JSON array in `Foods.unitsJson`. Keeping them
/// with the food row means search results and backups do not need a join.
class FoodUnit {
  const FoodUnit({required this.label, required this.grams});

  final String label;

  /// Grams per one unit.
  final double grams;

  bool get isValid => label.trim().isNotEmpty && grams.isFinite && grams > 0;

  FoodUnit normalized() => FoodUnit(label: label.trim(), grams: grams);

  Map<String, dynamic> toJson() => {'label': label, 'grams': grams};

  static FoodUnit? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final label = raw['label'];
    final grams = raw['grams'];
    if (label is! String || grams is! num) return null;
    final unit = FoodUnit(label: label, grams: grams.toDouble());
    return unit.isValid ? unit.normalized() : null;
  }

  @override
  bool operator ==(Object other) =>
      other is FoodUnit && other.label == label && other.grams == grams;

  @override
  int get hashCode => Object.hash(label, grams);

  @override
  String toString() => '$label=${grams}g';
}

/// Decodes the JSON array stored on a food. Invalid entries are ignored so a
/// bad row cannot break the add-food screen.
///
/// Results are cached by the raw string: the same few hundred `unitsJson`
/// values repeat across rows and rebuilds, so parsing once avoids repeated
/// `jsonDecode` calls in list items.
final Map<String, List<FoodUnit>> _unitsCache = {};

List<FoodUnit> decodeFoodUnits(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const [];
  final cached = _unitsCache[trimmed];
  if (cached != null) return cached;
  dynamic decoded;
  try {
    decoded = jsonDecode(trimmed);
  } catch (_) {
    return _storeUnits(trimmed, const []);
  }
  if (decoded is! List) return _storeUnits(trimmed, const []);
  final units = <FoodUnit>[];
  final labels = <String>{};
  for (final item in decoded) {
    final unit = FoodUnit.tryParse(item);
    if (unit == null || !labels.add(unit.label)) continue;
    units.add(unit);
  }
  return _storeUnits(trimmed, List.unmodifiable(units));
}

List<FoodUnit> _storeUnits(String key, List<FoodUnit> units) {
  // Bound the cache so importing large external libraries cannot grow it
  // without limit.
  if (_unitsCache.length >= 2048) _unitsCache.clear();
  _unitsCache[key] = units;
  return units;
}

/// Encodes units for `Foods.unitsJson`. Invalid or duplicate units are
/// dropped; the order is preserved because the first unit is the default.
String encodeFoodUnits(Iterable<FoodUnit> units) {
  final valid = <FoodUnit>[];
  final labels = <String>{};
  for (final raw in units) {
    final unit = raw.normalized();
    if (!unit.isValid || !labels.add(unit.label)) continue;
    valid.add(unit);
  }
  if (valid.isEmpty) return '[]';
  return jsonEncode([for (final unit in valid) unit.toJson()]);
}

/// Best-effort fallback for rows created before structured units existed.
///
/// A legacy `portionLabel` looks like "1个", "2片", "10个", "半个" or "100g".
/// We only derive a unit when the label names a real serving and the amount
/// can be parsed. Gram labels deliberately return null: the UI already has a
/// dedicated 克 option.
final RegExp _servingLabelPattern = RegExp(r'^(\d+(?:\.\d+)?|半)\s*(.+)$');
final RegExp _gramUnitPattern = RegExp(r'^(g|gram|grams|克|千克|kg|ml|毫升|升|l)$');

FoodUnit? legacyUnitFromPortionLabel(String label, double portionGrams) {
  final text = label.trim();
  if (text.isEmpty || !portionGrams.isFinite || portionGrams <= 0) return null;
  final match = _servingLabelPattern.firstMatch(text);
  if (match == null) return null;
  final rawAmount = match.group(1)!;
  final unitLabel = match.group(2)!.trim();
  if (unitLabel.isEmpty) return null;
  final lower = unitLabel.toLowerCase();
  if (_gramUnitPattern.hasMatch(lower)) {
    return null;
  }
  final amount = rawAmount == '半' ? 0.5 : double.tryParse(rawAmount);
  if (amount == null || !amount.isFinite || amount <= 0) return null;
  final grams = portionGrams / amount;
  if (!grams.isFinite || grams <= 0) return null;
  return FoodUnit(label: unitLabel, grams: grams);
}

/// Units for a food: explicit JSON first, otherwise one derived from the
/// legacy label. Empty means gram-only.
List<FoodUnit> resolveFoodUnits({
  required String unitsJson,
  required String portionLabel,
  required double portionGrams,
}) {
  final explicit = decodeFoodUnits(unitsJson);
  if (explicit.isNotEmpty) return explicit;
  final legacy = legacyUnitFromPortionLabel(portionLabel, portionGrams);
  return legacy == null ? const [] : [legacy];
}

/// Picks the unit a portion label refers to, falling back to the first unit.
///
/// "大个（圆）" and "大个（方）" can share a prefix, so the longest matching
/// label wins.
FoodUnit? preferredUnit(List<FoodUnit> units, String portionLabel) {
  if (units.isEmpty) return null;
  final label = portionLabel.trim();
  FoodUnit? best;
  for (final unit in units) {
    if (!label.contains(unit.label)) continue;
    if (best == null || unit.label.length > best.label.length) best = unit;
  }
  return best ?? units.first;
}

/// Matches a described unit label ("碗", "小碗") against a food's units.
///
/// Exact label wins; otherwise the longest label that contains, or is
/// contained by, the described label.
FoodUnit? matchFoodUnit(List<FoodUnit> units, String label) {
  final query = label.trim();
  if (query.isEmpty) return null;
  FoodUnit? best;
  for (final unit in units) {
    final candidate = unit.label.trim();
    if (candidate.isEmpty) continue;
    if (candidate == query) return unit;
    if (candidate.contains(query) || query.contains(candidate)) {
      if (best == null || candidate.length > best.label.length) best = unit;
    }
  }
  return best;
}

/// How many of [unit] make up [portionGrams]. Returns 1 for a missing unit.
double amountForPortion({
  required double portionGrams,
  required FoodUnit? unit,
}) {
  if (unit == null || unit.grams <= 0) return portionGrams;
  final amount = portionGrams / unit.grams;
  return amount.isFinite && amount > 0 ? amount : 1;
}
