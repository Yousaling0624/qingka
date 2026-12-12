import '../db/app_database.dart';

class SettingsKeys {
  static const aiBaseUrl = 'ai.baseUrl';
  static const aiModel = 'ai.model';
  static const aiEnabled = 'ai.enabled';
  static const aiDailyLimit = 'ai.dailyLimit';
  static const aiRequestsDate = 'ai.requestsDate';
  static const aiRequestsCount = 'ai.requestsCount';
  static const fastingEnabled = 'fasting.enabled';
  static const fastingStartHour = 'fasting.startHour';
  static const fastingEndHour = 'fasting.endHour';
  static const fastingProtocol = 'fasting.protocol';
  static const demoHealth = 'health.demo';
  static const notificationsEnabled = 'notifications.enabled';
  static const reduceGlass = 'ui.reduceGlass';
  static const goalMode = 'targets.goalMode';
  static const fixedDeficit = 'targets.fixedDeficit';
  static const preferencesAvoid = 'preferences.avoid';
  static const lastBackupAt = 'backup.lastExportedAt';
}

class DaySummary {
  const DaySummary({
    required this.day,
    required this.intake,
    required this.burn,
    required this.deficit,
    required this.activeCalories,
  });

  final DateTime day;
  final double intake;
  final double burn;
  final double deficit;
  final double activeCalories;
}

class HealthSummary {
  const HealthSummary({
    required this.activeCalories,
    required this.steps,
    required this.source,
    this.updatedAt,
    this.stale = false,
  });

  final double activeCalories;
  final int steps;
  final String source;
  final DateTime? updatedAt;
  final bool stale;

  bool get hasData => activeCalories > 0 || steps > 0;
}

class AiConfig {
  const AiConfig({
    required this.baseUrl,
    required this.model,
    required this.apiKey,
    required this.enabled,
    required this.dailyLimit,
  });

  final String baseUrl;
  final String model;
  final String apiKey;
  final bool enabled;
  final int dailyLimit;

  bool get isReady =>
      enabled && baseUrl.trim().isNotEmpty && model.trim().isNotEmpty;

  bool get hasKey => apiKey.trim().isNotEmpty;

  static const defaults = AiConfig(
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    model: 'qwen3-vl-plus',
    apiKey: '',
    enabled: true,
    dailyLimit: 20,
  );

  AiConfig copyWith({
    String? baseUrl,
    String? model,
    String? apiKey,
    bool? enabled,
    int? dailyLimit,
  }) => AiConfig(
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    apiKey: apiKey ?? this.apiKey,
    enabled: enabled ?? this.enabled,
    dailyLimit: dailyLimit ?? this.dailyLimit,
  );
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
      gramsMin: gramsMin,
      gramsMax: gramsMax,
      caloriesMin: caloriesMin,
      caloriesMax: caloriesMax,
      assumptions: assumptions,
    );
  }
}

class AiFoodResult {
  const AiFoodResult({
    required this.items,
    this.note,
    this.imageQuality,
    this.mock = false,
  });

  final List<AiFoodItem> items;
  final String? note;
  final String? imageQuality;
  final bool mock;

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
}

class FastingPlan {
  const FastingPlan({
    required this.enabled,
    required this.startHour,
    required this.endHour,
    required this.protocol,
  });

  final bool enabled;
  final int startHour;
  final int endHour;
  final String protocol;

  static const defaults = FastingPlan(
    enabled: true,
    startHour: 12,
    endHour: 20,
    protocol: '16:8',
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
