import '../db/app_database.dart';
import 'food_units.dart';

class SettingsKeys {
  static const aiBaseUrl = 'ai.baseUrl';
  static const aiModel = 'ai.model';
  static const aiEnabled = 'ai.enabled';
  static const aiCopyDate = 'ai.copy.date';
  static const aiCopySignature = 'ai.copy.signature';
  static const aiCopyAttemptSignature = 'ai.copy.attemptSignature';
  static const aiCopyGreeting = 'ai.copy.greeting';
  static const aiCopyTip = 'ai.copy.tip';
  static const aiTargetsSignature = 'ai.targets.signature';
  static const aiTargetsCache = 'ai.targets.cache';
  static const aiTargetsUpdatedAt = 'ai.targets.updatedAt';
  static const aiEngine = 'ai.engine';
  static const strictFoodLibraryMatch = 'ai.strict.foodLibraryMatch';
  static const cloudEnableSearch = 'ai.cloud.enableSearch';
  static const localModelTier = 'ai.local.tier';
  static const localModelSource = 'ai.local.source';
  static const localModelAccelerator = 'ai.local.accelerator';
  static const localModelPerformance = 'ai.local.performance';
  static const localModelLoraEnabled = 'ai.local.lora.enabled';
  static const localModelLoraScale = 'ai.local.lora.scale';
  static const trendAdviceCachePrefix = 'ai.trendAdvice.cache.';
  static const trendAdviceAttemptPrefix = 'ai.trendAdvice.attempt.';
  static const fastingEnabled = 'fasting.enabled';
  static const fastingStartHour = 'fasting.startHour';
  static const fastingEndHour = 'fasting.endHour';
  static const fastingMealPlan = 'fasting.mealPlan';
  static const demoHealth = 'health.demo';
  static const notificationHealthEnabled = 'health.notification.enabled';
  static const notificationsEnabled = 'notifications.enabled';
  static const remindersEnabled = 'reminders.enabled';
  static const reminderFasting = 'reminders.fasting';
  static const reminderBreakfastEnabled = 'reminders.breakfast.enabled';
  static const reminderBreakfastMinutes = 'reminders.breakfast.minutes';
  static const reminderLunchEnabled = 'reminders.lunch.enabled';
  static const reminderLunchMinutes = 'reminders.lunch.minutes';
  static const reminderDinnerEnabled = 'reminders.dinner.enabled';
  static const reminderDinnerMinutes = 'reminders.dinner.minutes';
  static const reminderWeighInEnabled = 'reminders.weighIn.enabled';
  static const reminderWeighInMinutes = 'reminders.weighIn.minutes';
  static const reminderWeeklyEnabled = 'reminders.weekly.enabled';
  static const reminderWeeklyWeekday = 'reminders.weekly.weekday';
  static const reminderWeeklyMinutes = 'reminders.weekly.minutes';
  static const healthWeightSyncedAt = 'health.weight.syncedAt';
  static const reduceGlass = 'ui.reduceGlass';
  static const goalMode = 'targets.goalMode';
  static const fixedDeficit = 'targets.fixedDeficit';
  static const preferencesAvoid = 'preferences.avoid';
  static const lastBackupAt = 'backup.lastExportedAt';
  static const webdavUrl = 'webdav.url';
  static const webdavUsername = 'webdav.username';
  static const webdavPath = 'webdav.path';
  static const webdavEnabled = 'webdav.enabled';
  static const webdavLastSyncAt = 'webdav.lastSyncAt';
  static const foodSeedVersion = 'foods.seedVersion';
  static const foodComboSeedVersion = 'foods.comboSeedVersion';
}

class DaySummary {
  const DaySummary({
    required this.day,
    required this.intake,
    required this.burn,
    required this.deficit,
    required this.activeCalories,
    this.proteinG = 0,
    this.fatG = 0,
    this.carbsG = 0,
    this.entryCount = 0,
    this.caloriesByMeal = const {},
  });

  final DateTime day;
  final double intake;
  final double burn;
  final double deficit;
  final double activeCalories;

  /// Macro totals for the day. Used by the trends AI summary; default to zero
  /// so existing call sites and tests keep working.
  final double proteinG;
  final double fatG;
  final double carbsG;

  /// Number of logged meal entries; zero means the day was not recorded.
  final int entryCount;

  /// Calories grouped by meal type (breakfast / lunch / dinner / snack).
  /// Used by the weekly and monthly reports; defaults to empty so older
  /// call sites and fixtures keep working.
  final Map<String, double> caloriesByMeal;

  bool get isLogged => intake > 0 || entryCount > 0;
}

/// How far the Health Connect connection has progressed.
///
/// Kept separate from [HealthSummary.hasData] so the UI can distinguish
/// "permission denied" from "connected but no data today" and "read failed".
enum HealthAccessState {
  /// Android < 9, work profile, private space or no Health Connect provider.
  unavailable,

  /// Android 13 or lower where Health Connect is not installed / outdated.
  needsInstallOrUpdate,

  /// Health Connect is available but the read permissions were not granted.
  unauthorized,

  /// Permissions granted and today's data was read successfully.
  authorized,

  /// Permissions granted but Health Connect has no samples for today yet.
  authorizedNoData,

  /// Reading or authorization failed with a readable reason in [message].
  failed,

  /// Demo mode, numbers are generated locally.
  demo,
}

abstract final class HealthSampleSource {
  static const demo = 'demo';
  static const healthConnect = 'health_connect';
  static const notification = 'notification';
  static const mixed = 'mixed';
}

class HealthSummary {
  const HealthSummary({
    required this.activeCalories,
    required this.steps,
    required this.source,
    this.updatedAt,
    this.stale = false,
    this.access = HealthAccessState.authorized,
    this.message,
    this.stepsGranted = true,
    this.activeCaloriesGranted = true,
    this.basalGranted = false,
    this.basalCalories,
    this.weightGranted = false,
    this.latestWeightKg,
    this.weightAt,
    this.canInstall = false,
    this.fromNotification = false,
    this.stepsFromNotification = false,
    this.activeCaloriesFromNotification = false,
    this.notificationSourceLabel,
  });

  final double activeCalories;
  final int steps;
  final String source;
  final DateTime? updatedAt;
  final bool stale;
  final HealthAccessState access;

  /// Readable reason shown as an inline notice, never a raw exception dump.
  final String? message;
  final bool stepsGranted;
  final bool activeCaloriesGranted;

  /// Health Connect basal metabolic rate in kcal/day. Null when the source
  /// does not provide one or the read permission was not granted.
  final bool basalGranted;
  final double? basalCalories;

  /// Health Connect weight read permission and latest valid record.
  final bool weightGranted;
  final double? latestWeightKg;
  final DateTime? weightAt;
  final bool canInstall;

  /// True when [activeCalories] / [steps] were parsed from a health-app
  /// notification instead of Health Connect.
  final bool fromNotification;

  /// Per-metric provenance for summaries that combine Health Connect with a
  /// health notification. Health Connect remains authoritative for each metric
  /// it can provide, while notifications fill only missing metrics.
  final bool stepsFromNotification;
  final bool activeCaloriesFromNotification;
  final String? notificationSourceLabel;

  bool get hasData => activeCalories > 0 || steps > 0;

  bool get usesNotification =>
      fromNotification ||
      stepsFromNotification ||
      activeCaloriesFromNotification;

  bool get hasHealthConnectActivity =>
      (!fromNotification && (activeCalories > 0 || steps > 0)) ||
      (activeCalories > 0 && !activeCaloriesFromNotification) ||
      (steps > 0 && !stepsFromNotification);

  bool get hasBasalCalories => (basalCalories ?? 0) > 0;

  bool get hasWeight => (latestWeightKg ?? 0) > 0;

  /// Copies the basal-metabolism fields onto another summary.
  ///
  /// Health Connect can provide BMR while notifications provide today's steps
  /// and active calories, so the selected summary needs to carry both.
  HealthSummary withBasalFrom(HealthSummary other) => HealthSummary(
    activeCalories: activeCalories,
    steps: steps,
    source: source,
    updatedAt: updatedAt,
    stale: stale,
    access: access,
    message: message,
    stepsGranted: stepsGranted,
    activeCaloriesGranted: activeCaloriesGranted,
    basalGranted: other.basalGranted,
    basalCalories: other.basalCalories,
    weightGranted: other.weightGranted,
    latestWeightKg: other.latestWeightKg,
    weightAt: other.weightAt,
    canInstall: canInstall,
    fromNotification: fromNotification,
    stepsFromNotification: stepsFromNotification,
    activeCaloriesFromNotification: activeCaloriesFromNotification,
    notificationSourceLabel: notificationSourceLabel,
  );

  bool get authorized =>
      access == HealthAccessState.authorized ||
      access == HealthAccessState.authorizedNoData;

  bool get isDemo => access == HealthAccessState.demo;

  bool get partiallyGranted =>
      authorized && (!stepsGranted || !activeCaloriesGranted);

  /// Placeholder used before the first read so the UI never falls back to
  /// synthesized demo numbers when permission has not been granted.
  static HealthSummary empty({
    HealthAccessState access = HealthAccessState.unauthorized,
    String? message,
  }) => HealthSummary(
    activeCalories: 0,
    steps: 0,
    source: switch (access) {
      HealthAccessState.unavailable => '不可用',
      HealthAccessState.needsInstallOrUpdate => '需要安装',
      HealthAccessState.unauthorized => '未授权',
      HealthAccessState.failed => '读取失败',
      HealthAccessState.demo => '演示数据',
      _ => 'Health Connect',
    },
    access: access,
    message: message,
  );
}

/// Which engine recognition requests should prefer.
///
/// [cloud] calls the configured OpenAI-compatible API first and automatically
/// falls back to a downloaded local model when the cloud request fails.
/// [local] always runs the downloaded on-device model and never calls the
/// cloud API, even when an API key is configured.
enum AiEngine { cloud, local }

extension AiEngineInfo on AiEngine {
  String get label => switch (this) {
    AiEngine.cloud => '云端 API',
    AiEngine.local => '本地模型',
  };
}

class AiConfig {
  const AiConfig({
    required this.baseUrl,
    required this.model,
    required this.apiKey,
    required this.enabled,
    this.engine = AiEngine.cloud,
    this.strictFoodLibraryMatch,
    this.cloudEnableSearch = false,
  });

  final String baseUrl;
  final String model;
  final String apiKey;
  final bool enabled;
  final AiEngine engine;

  /// User override for strict local-library matching. When null, local
  /// engine enables it by default and cloud engine keeps legacy behavior.
  final bool? strictFoodLibraryMatch;

  /// Optional cloud-side web search (`enable_search`) for providers that
  /// support it (DashScope); never sent to incompatible providers.
  final bool cloudEnableSearch;

  bool get effectiveStrictLibraryMatch =>
      strictFoodLibraryMatch ?? engine == AiEngine.local;

  bool get isReady =>
      enabled && baseUrl.trim().isNotEmpty && model.trim().isNotEmpty;

  bool get hasKey => apiKey.trim().isNotEmpty;

  /// True when the cloud chat endpoint is usable for this config. A config
  /// switched to [AiEngine.local] deliberately reports false so cloud-only
  /// features stop making requests and use their local fallbacks.
  bool get isChatReady => engine == AiEngine.cloud && isReady && hasKey;

  static const defaults = AiConfig(
    baseUrl: 'https://api.deepseek.com/v1',
    model: 'deepseek-chat',
    apiKey: '',
    enabled: true,
  );

  AiConfig copyWith({
    String? baseUrl,
    String? model,
    String? apiKey,
    bool? enabled,
    AiEngine? engine,
    bool? strictFoodLibraryMatch,
    bool? cloudEnableSearch,
  }) => AiConfig(
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    apiKey: apiKey ?? this.apiKey,
    enabled: enabled ?? this.enabled,
    engine: engine ?? this.engine,
    strictFoodLibraryMatch:
        strictFoodLibraryMatch ?? this.strictFoodLibraryMatch,
    cloudEnableSearch: cloudEnableSearch ?? this.cloudEnableSearch,
  );
}

/// Presets offered on the AI settings page. The stored config still has a
/// single Base URL / Key / model; the preset is derived from the URL so old
/// Qwen configs show up as [AiPreset.custom] and keep working.
enum AiPreset { deepSeek, openAi, custom }

extension AiPresetInfo on AiPreset {
  String get label => switch (this) {
    AiPreset.deepSeek => 'DeepSeek',
    AiPreset.openAi => 'OpenAI',
    AiPreset.custom => '自定义',
  };

  String? get baseUrl => switch (this) {
    AiPreset.deepSeek => 'https://api.deepseek.com/v1',
    AiPreset.openAi => 'https://api.openai.com/v1',
    AiPreset.custom => null,
  };
}

AiPreset aiPresetForBaseUrl(String baseUrl) {
  final uri = Uri.tryParse(baseUrl.trim());
  return switch (uri?.host.toLowerCase()) {
    'api.deepseek.com' => AiPreset.deepSeek,
    'api.openai.com' => AiPreset.openAi,
    _ => AiPreset.custom,
  };
}

class AiFoodItem {
  const AiFoodItem({
    required this.name,
    required this.grams,
    required this.calories,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.sodiumMg,
    this.confidence = 0.6,
    this.gramsMin,
    this.gramsMax,
    this.caloriesMin,
    this.caloriesMax,
    this.assumptions = const [],
    this.category,
    this.bbox,
    this.photoPath,
    this.components = const [],
    this.quantity,
    this.unit,
    this.alternatives = const [],
    this.fromLibrary = false,
    this.foodId,
    this.logOnly = false,
    this.units = const [],
    this.portionLabel,
    this.local = false,
    this.fallbackFromCloud = false,
  });

  final String name;
  final double grams;
  final double calories;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final double sodiumMg;
  final double confidence;
  final double? gramsMin;
  final double? gramsMax;
  final double? caloriesMin;
  final double? caloriesMax;
  final List<String> assumptions;

  /// Food-library category when the model provides one.
  final String? category;

  /// Normalized `[x, y, width, height]` region of the source photo.
  final List<double>? bbox;

  /// Per-dish cropped thumbnail; falls back to the full photo when absent.
  final String? photoPath;

  /// Original split items when this record was merged into one whole meal.
  /// Empty for ordinary dishes; the photo flow uses it for the expandable
  /// detail view and the "拆分为明细" action.
  final List<AiFoodItem> components;

  /// Amount in [unit] as the user described it (e.g. 2 for "两碗"). Null when
  /// the portion is gram-only.
  final double? quantity;

  /// Household unit label the user described (e.g. "碗"); null for grams.
  final String? unit;

  /// Alternative candidate dish names proposed by the model (Top-2 backup
  /// labels for multi-path library matching); empty when not provided.
  final List<String> alternatives;

  /// True when nutrition was taken from the local food library rather than
  /// estimated by the model.
  final bool fromLibrary;

  /// Bound row in `foods` when matched from the library or saved as custom.
  final String? foodId;

  /// True when the item is confirmed for this meal only and must not be
  /// silently persisted into `foods` (also set for adopted online results
  /// that the user chose not to save to the library).
  final bool logOnly;

  /// Unconfirmed AI estimate that still needs library / online / log-only
  /// confirmation before a strict-library save.
  bool get isLibraryUnconfirmed => !fromLibrary && !logOnly && foodId == null;

  /// Typical serving units suggested by the model (e.g. 1 个 = 35g).
  final List<FoodUnit> units;

  /// Default serving description suggested by the model (e.g. "1个").
  final String? portionLabel;

  /// Whether this item was estimated by the on-device local model.
  final bool local;

  /// Whether the local estimate was used after the cloud API failed.
  final bool fallbackFromCloud;

  AiFoodItem copyWith({
    String? name,
    double? grams,
    double? calories,
    double? proteinG,
    double? fatG,
    double? carbsG,
    double? sodiumMg,
    double? confidence,
    double? gramsMin,
    double? gramsMax,
    double? caloriesMin,
    double? caloriesMax,
    List<String>? assumptions,
    String? category,
    List<double>? bbox,
    String? photoPath,
    List<AiFoodItem>? components,
    double? quantity,
    String? unit,
    List<String>? alternatives,
    bool? fromLibrary,
    String? foodId,
    bool clearFoodId = false,
    bool? logOnly,
    List<FoodUnit>? units,
    String? portionLabel,
    bool? local,
    bool? fallbackFromCloud,
  }) => AiFoodItem(
    name: name ?? this.name,
    grams: grams ?? this.grams,
    calories: calories ?? this.calories,
    proteinG: proteinG ?? this.proteinG,
    fatG: fatG ?? this.fatG,
    carbsG: carbsG ?? this.carbsG,
    sodiumMg: sodiumMg ?? this.sodiumMg,
    confidence: confidence ?? this.confidence,
    gramsMin: gramsMin ?? this.gramsMin,
    gramsMax: gramsMax ?? this.gramsMax,
    caloriesMin: caloriesMin ?? this.caloriesMin,
    caloriesMax: caloriesMax ?? this.caloriesMax,
    assumptions: assumptions ?? this.assumptions,
    category: category ?? this.category,
    bbox: bbox ?? this.bbox,
    photoPath: photoPath ?? this.photoPath,
    components: components ?? this.components,
    quantity: quantity ?? this.quantity,
    unit: unit ?? this.unit,
    alternatives: alternatives ?? this.alternatives,
    fromLibrary: fromLibrary ?? this.fromLibrary,
    foodId: clearFoodId ? null : (foodId ?? this.foodId),
    logOnly: logOnly ?? this.logOnly,
    units: units ?? this.units,
    portionLabel: portionLabel ?? this.portionLabel,
    local: local ?? this.local,
    fallbackFromCloud: fallbackFromCloud ?? this.fallbackFromCloud,
  );

  AiFoodItem scaledTo(double newGrams) {
    final ratio = grams <= 0 ? 1.0 : newGrams / grams;
    return AiFoodItem(
      name: name,
      grams: newGrams,
      calories: calories * ratio,
      proteinG: proteinG * ratio,
      fatG: fatG * ratio,
      carbsG: carbsG * ratio,
      sodiumMg: sodiumMg * ratio,
      confidence: confidence,
      gramsMin: gramsMin == null ? null : gramsMin! * ratio,
      gramsMax: gramsMax == null ? null : gramsMax! * ratio,
      caloriesMin: caloriesMin == null ? null : caloriesMin! * ratio,
      caloriesMax: caloriesMax == null ? null : caloriesMax! * ratio,
      assumptions: assumptions,
      category: category,
      bbox: bbox,
      photoPath: photoPath,
      components: [
        for (final component in components)
          component.scaledTo(component.grams * ratio),
      ],
      quantity: quantity == null ? null : quantity! * ratio,
      unit: unit,
      alternatives: alternatives,
      fromLibrary: fromLibrary,
      foodId: foodId,
      logOnly: logOnly,
      units: units,
      portionLabel: portionLabel,
      local: local,
      fallbackFromCloud: fallbackFromCloud,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'grams': grams,
    'calories': calories,
    'protein_g': proteinG,
    'fat_g': fatG,
    'carbs_g': carbsG,
    'sodium_mg': sodiumMg,
    'confidence': confidence,
    if (gramsMin != null) 'grams_min': gramsMin,
    if (gramsMax != null) 'grams_max': gramsMax,
    if (caloriesMin != null) 'calories_min': caloriesMin,
    if (caloriesMax != null) 'calories_max': caloriesMax,
    'assumptions': assumptions,
    if (category != null) 'category': category,
    if (bbox != null) 'bbox': bbox,
    if (photoPath != null) 'photo_path': photoPath,
    if (components.isNotEmpty)
      'components': [for (final c in components) c.toJson()],
    if (quantity != null) 'quantity': quantity,
    if (unit != null) 'unit': unit,
    if (alternatives.isNotEmpty) 'alternatives': alternatives,
    'from_library': fromLibrary,
    if (foodId != null) 'food_id': foodId,
    'log_only': logOnly,
    if (units.isNotEmpty) 'units': [for (final u in units) u.toJson()],
    if (portionLabel != null) 'portion_label': portionLabel,
    'local': local,
    'fallback_from_cloud': fallbackFromCloud,
  };

  /// Parses a serialized item. Legacy payloads missing optional fields (such
  /// as `alternatives`) fall back to defaults. Numeric nutrition keys accept
  /// either snake_case JSON or camelCase storage conventions.
  static AiFoodItem fromJson(Map<String, dynamic> json) {
    double readNum(List<String> keys, double fallback) {
      for (final k in keys) {
        final v = json[k];
        if (v is num) return v.toDouble();
        if (v is String) {
          final p = double.tryParse(v);
          if (p != null) return p;
        }
      }
      return fallback;
    }

    List<String> readStrings(dynamic raw) {
      if (raw is! List) return const [];
      return [
        for (final e in raw)
          if (e.toString().trim().isNotEmpty) e.toString().trim(),
      ];
    }

    double? readOptional(List<String> keys) {
      for (final k in keys) {
        final v = json[k];
        if (v is num) return v.toDouble();
        if (v is String) {
          final p = double.tryParse(v);
          if (p != null) return p;
        }
      }
      return null;
    }

    return AiFoodItem(
      name: (json['name'] ?? '').toString(),
      grams: readNum(const ['grams'], 100),
      calories: readNum(const ['calories'], 0),
      proteinG: readNum(const ['protein_g', 'proteinG'], 0),
      fatG: readNum(const ['fat_g', 'fatG'], 0),
      carbsG: readNum(const ['carbs_g', 'carbsG'], 0),
      sodiumMg: readNum(const ['sodium_mg', 'sodiumMg'], 0),
      confidence: readNum(const ['confidence'], 0.6),
      gramsMin: readOptional(const ['grams_min', 'gramsMin']),
      gramsMax: readOptional(const ['grams_max', 'gramsMax']),
      caloriesMin: readOptional(const ['calories_min', 'caloriesMin']),
      caloriesMax: readOptional(const ['calories_max', 'caloriesMax']),
      assumptions: readStrings(json['assumptions']),
      category: json['category']?.toString(),
      bbox: json['bbox'] is List
          ? [for (final e in json['bbox'] as List) (e as num).toDouble()]
          : null,
      photoPath: (json['photo_path'] ?? json['photoPath'])?.toString(),
      components: json['components'] is List
          ? [
              for (final e in json['components'] as List)
                if (e is Map) AiFoodItem.fromJson(Map<String, dynamic>.from(e)),
            ]
          : const [],
      quantity: readOptional(const ['quantity']),
      unit: json['unit']?.toString(),
      alternatives: readStrings(json['alternatives']),
      fromLibrary: json['from_library'] == true || json['fromLibrary'] == true,
      foodId: (json['food_id'] ?? json['foodId'])?.toString(),
      logOnly: json['log_only'] == true || json['logOnly'] == true,
      units: json['units'] is List
          ? [for (final e in json['units'] as List) FoodUnit.tryParse(e)]
                .nonNulls
                .toList()
          : const [],
      portionLabel: (json['portion_label'] ?? json['portionLabel'])?.toString(),
      local: json['local'] == true,
      fallbackFromCloud:
          json['fallback_from_cloud'] == true ||
          json['fallbackFromCloud'] == true,
    );
  }
}

/// Typical serving profile estimated by the model for a named dish.
///
/// Used when creating a custom food: the model chooses a sensible serving
/// (e.g. 1 个汤包 = 35g) instead of the user having to accept 100g.
class FoodEstimate {
  const FoodEstimate({
    required this.name,
    required this.grams,
    required this.calories,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.sodiumMg,
    this.category,
    this.portionLabel,
    this.units = const [],
    this.confidence = 0.6,
    this.assumptions = const [],
    this.local = false,
    this.fallbackFromCloud = false,
  });

  final String name;

  /// Grams in one typical serving (the first unit when [units] is non-empty).
  final double grams;
  final double calories;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final double sodiumMg;
  final String? category;
  final String? portionLabel;
  final List<FoodUnit> units;
  final double confidence;
  final List<String> assumptions;

  /// Whether this estimate came from the on-device model.
  final bool local;

  /// Whether the local estimate was used after the cloud API failed.
  final bool fallbackFromCloud;

  FoodEstimate copyWith({
    List<String>? assumptions,
    bool? local,
    bool? fallbackFromCloud,
  }) => FoodEstimate(
    name: name,
    grams: grams,
    calories: calories,
    proteinG: proteinG,
    fatG: fatG,
    carbsG: carbsG,
    sodiumMg: sodiumMg,
    category: category,
    portionLabel: portionLabel,
    units: units,
    confidence: confidence,
    assumptions: assumptions ?? this.assumptions,
    local: local ?? this.local,
    fallbackFromCloud: fallbackFromCloud ?? this.fallbackFromCloud,
  );

  double get _per100 => grams <= 0 ? 0 : 100 / grams;

  double get caloriesPer100g => calories * _per100;
  double get proteinPer100g => proteinG * _per100;
  double get fatPer100g => fatG * _per100;
  double get carbsPer100g => carbsG * _per100;
  double get sodiumPer100g => sodiumMg * _per100;
}

class AiFoodResult {
  const AiFoodResult({
    required this.items,
    this.note,
    this.imageQuality,
    this.ocrText,
    this.mock = false,
    this.local = false,
    this.fallbackFromCloud = false,
  });

  final List<AiFoodItem> items;
  final String? note;
  final String? imageQuality;

  /// Cleaned offline OCR text scanned from packaging / labels, if any.
  final String? ocrText;
  final bool mock;

  /// Whether the result came from the on-device model.
  final bool local;

  /// Whether the local result was used after the cloud API failed.
  final bool fallbackFromCloud;

  double get totalCalories =>
      items.fold(0.0, (sum, item) => sum + item.calories);
}

/// Result of parsing one conversational meal description.
class AiDescribeResult {
  const AiDescribeResult({
    required this.items,
    this.reply,
    this.mealType,
    this.note,
    this.mock = false,
    this.local = false,
    this.fallbackFromCloud = false,
  });

  /// Complete updated draft list after applying the user's latest message.
  final List<AiFoodItem> items;

  /// Short assistant reply explaining how the message was understood.
  final String? reply;

  /// Explicit meal slot mentioned by the user
  /// (`breakfast`/`lunch`/`dinner`/`snack`), when any.
  final String? mealType;

  final String? note;
  final bool mock;

  /// Whether the result came from the on-device model.
  final bool local;

  /// Whether the local result was used after the cloud API failed.
  final bool fallbackFromCloud;

  double get totalCalories =>
      items.fold(0.0, (sum, item) => sum + item.calories);
}

class DayTotals {
  const DayTotals({
    required this.calories,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.sodiumMg,
  });

  final double calories;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final double sodiumMg;

  static const zero = DayTotals(
    calories: 0,
    proteinG: 0,
    fatG: 0,
    carbsG: 0,
    sodiumMg: 0,
  );

  factory DayTotals.fromEntries(Iterable<MealEntry> entries) {
    var calories = 0.0;
    var protein = 0.0;
    var fat = 0.0;
    var carbs = 0.0;
    var sodium = 0.0;
    for (final e in entries) {
      calories += e.calories;
      protein += e.proteinG;
      fat += e.fatG;
      carbs += e.carbsG;
      sodium += e.sodiumMg;
    }
    return DayTotals(
      calories: calories,
      proteinG: protein,
      fatG: fat,
      carbsG: carbs,
      sodiumMg: sodium,
    );
  }
}

class RecommendedItem {
  const RecommendedItem({
    required this.food,
    required this.grams,
    required this.calories,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.sodiumMg,
  });

  final Food food;
  final double grams;
  final double calories;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final double sodiumMg;
}

class MealRecommendation {
  const MealRecommendation({
    required this.title,
    required this.reason,
    required this.items,
    required this.calories,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.sodiumMg,
    required this.tag,
    this.fromAi = false,
  });

  final String title;
  final String reason;
  final List<RecommendedItem> items;
  final double calories;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final double sodiumMg;
  final String tag;
  final bool fromAi;
}

/// Result of the next-meal pipeline: either three AI plans or the local
/// engine fallback, plus a one-shot error for the UI when AI failed.
class RecommendationResult {
  const RecommendationResult({
    this.recommendations = const [],
    this.fromAi = false,
    this.aiError,
  });

  final List<MealRecommendation> recommendations;
  final bool fromAi;
  final String? aiError;

  static const empty = RecommendationResult();
}

/// Home daily copy: a greeting used as the large title and a short tip shown
/// as the second subtitle line. [fromAi] controls the little sparkle icon.
class DailyCopy {
  const DailyCopy({
    required this.greeting,
    required this.tip,
    this.fromAi = false,
  });

  final String greeting;
  final String tip;
  final bool fromAi;
}

/// How meals are arranged inside the fixed 8-hour eating window.
enum FastingMealPlan {
  threeMeals('three_meals', '吃三餐'),
  twoMeals('two_meals', '吃两餐');

  const FastingMealPlan(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static FastingMealPlan fromStorage(String? raw) {
    for (final plan in values) {
      if (plan.storageValue == raw) return plan;
    }
    return FastingMealPlan.threeMeals;
  }
}

/// Fixed 16:8 fasting plan: a 16-hour fast and an 8-hour eating window that
/// starts at [startHour]. The end hour is always derived so the window can
/// never drift away from 16:8.
class FastingPlan {
  const FastingPlan({
    required this.enabled,
    required this.startHour,
    this.mealPlan = FastingMealPlan.threeMeals,
  });

  final bool enabled;
  final int startHour;
  final FastingMealPlan mealPlan;

  static const eatingHours = 8;
  static const fastingHours = 24 - eatingHours;

  int get endHour => (startHour + eatingHours) % 24;

  static const defaults = FastingPlan(
    enabled: true,
    startHour: 12,
    mealPlan: FastingMealPlan.threeMeals,
  );

  DateTime windowStart(DateTime day) =>
      DateTime(day.year, day.month, day.day, startHour);

  DateTime windowEnd(DateTime day) {
    if (endHour > startHour) {
      return DateTime(day.year, day.month, day.day, endHour);
    }
    return DateTime(
      day.year,
      day.month,
      day.day,
      endHour,
    ).add(const Duration(days: 1));
  }

  bool isEatingWindow(DateTime now) {
    final todayStart = windowStart(now);
    final todayEnd = windowEnd(now);
    if (!now.isBefore(todayStart)) return now.isBefore(todayEnd);
    // Windows that cross midnight (endHour <= startHour) are still open in
    // the early hours of the next day, so check yesterday's window too.
    final yesterday = now.subtract(const Duration(days: 1));
    final previousStart = windowStart(yesterday);
    final previousEnd = windowEnd(yesterday);
    return !now.isBefore(previousStart) && now.isBefore(previousEnd);
  }

  FastingStatus status(DateTime now) {
    final todayStart = windowStart(now);
    final todayEnd = windowEnd(now);
    if (now.isBefore(todayStart)) {
      final yesterday = now.subtract(const Duration(days: 1));
      final previousStart = windowStart(yesterday);
      final previousEnd = windowEnd(yesterday);
      if (!now.isBefore(previousStart) && now.isBefore(previousEnd)) {
        return FastingStatus(
          isEatingWindow: true,
          target: previousEnd,
          windowStart: previousStart,
          windowEnd: previousEnd,
          label: '进食窗口',
        );
      }
      return FastingStatus(
        isEatingWindow: false,
        target: todayStart,
        windowStart: todayStart,
        windowEnd: todayEnd,
        label: '断食中',
      );
    }
    if (now.isBefore(todayEnd)) {
      return FastingStatus(
        isEatingWindow: true,
        target: todayEnd,
        windowStart: todayStart,
        windowEnd: todayEnd,
        label: '进食窗口',
      );
    }
    final nextStart = windowStart(now.add(const Duration(days: 1)));
    return FastingStatus(
      isEatingWindow: false,
      target: nextStart,
      windowStart: nextStart,
      windowEnd: windowEnd(now.add(const Duration(days: 1))),
      label: '断食中',
    );
  }
}

class FastingStatus {
  const FastingStatus({
    required this.isEatingWindow,
    required this.target,
    required this.windowStart,
    required this.windowEnd,
    required this.label,
  });

  final bool isEatingWindow;
  final DateTime target;
  final DateTime windowStart;
  final DateTime windowEnd;
  final String label;

  Duration remaining(DateTime now) => target.difference(now);

  double progress(DateTime now) {
    if (isEatingWindow) {
      final total = windowEnd.difference(windowStart);
      if (total.inSeconds <= 0) return 0;
      return (now.difference(windowStart).inSeconds / total.inSeconds).clamp(
        0.0,
        1.0,
      );
    }
    final total = _fastingDuration();
    if (total.inSeconds <= 0) return 0;
    final remaining = target.difference(now);
    return (1 - remaining.inSeconds / total.inSeconds).clamp(0.0, 1.0);
  }

  Duration _fastingDuration() {
    final eating = windowEnd.difference(windowStart);
    final fasting = const Duration(hours: 24) - eating;
    return fasting.isNegative ? const Duration(hours: 16) : fasting;
  }
}
