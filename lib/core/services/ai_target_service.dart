import 'dart:convert';
import 'dart:math' as math;

import '../db/app_database.dart';
import '../models/models.dart';
import '../utils/dates.dart';
import '../utils/nutrition.dart';
import 'ai_service.dart';

/// Where the targets on the settings page came from.
enum TargetPlanSource { ai, aiCache, local }

/// A full daily plan returned by [TargetPlanService].
class TargetPlan {
  const TargetPlan({
    required this.calories,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.sodiumMg,
    required this.deficit,
    required this.bmr,
    required this.bmrFromHealth,
    required this.activeCalories,
    required this.source,
    this.reason,
    this.error,
  });

  final int calories;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final int sodiumMg;
  final double deficit;
  final double bmr;
  final bool bmrFromHealth;
  final double activeCalories;
  final TargetPlanSource source;
  final String? reason;

  /// Non-null when AI was attempted but failed and the local plan was used.
  final String? error;

  MacroTargets get macros => MacroTargets(
    calories: calories,
    proteinG: proteinG,
    fatG: fatG,
    carbsG: carbsG,
    sodiumMg: sodiumMg,
  );

  double get tdee => bmr + activeCalories;

  bool get fromAi =>
      source == TargetPlanSource.ai || source == TargetPlanSource.aiCache;

  TargetPlan withError(String message) => TargetPlan(
    calories: calories,
    proteinG: proteinG,
    fatG: fatG,
    carbsG: carbsG,
    sodiumMg: sodiumMg,
    deficit: deficit,
    bmr: bmr,
    bmrFromHealth: bmrFromHealth,
    activeCalories: activeCalories,
    source: source,
    reason: reason,
    error: message,
  );
}

/// Validated JSON payload returned by the model.
class AiTargetSuggestion {
  const AiTargetSuggestion({
    required this.calories,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.sodiumMg,
    required this.deficit,
    required this.reason,
  });

  final int calories;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final int sodiumMg;
  final double deficit;
  final String reason;

  Map<String, dynamic> toJson() => {
    'calories': calories,
    'protein_g': proteinG,
    'fat_g': fatG,
    'carbs_g': carbsG,
    'sodium_mg': sodiumMg,
    'deficit_kcal': deficit,
    'reason': reason,
  };

  static AiTargetSuggestion parse(
    String content, {
    required String sex,
    required double weightKg,
    double? bmr,
  }) {
    final json = AiService.decodeJsonObject(content);
    if (json == null) {
      throw AiException('无法解析 AI 目标，请稍后重试');
    }
    final raw = json['targets'] is Map ? json['targets'] as Map : json;
    return _fromMap(raw, sex: sex, weightKg: weightKg, bmr: bmr);
  }

  static AiTargetSuggestion? fromJson(
    Map<String, dynamic> json, {
    required String sex,
    required double weightKg,
    double? bmr,
  }) {
    try {
      return _fromMap(json, sex: sex, weightKg: weightKg, bmr: bmr);
    } on AiException {
      return null;
    }
  }

  static AiTargetSuggestion _fromMap(
    Map<dynamic, dynamic> json, {
    required String sex,
    required double weightKg,
    double? bmr,
  }) {
    final suggestion = AiTargetSuggestion(
      calories: _num(json['calories'] ?? json['calorie_target'], 0).round(),
      proteinG: _num(json['protein_g'] ?? json['protein'], 0).toDouble(),
      fatG: _num(json['fat_g'] ?? json['fat'], 0).toDouble(),
      carbsG: _num(json['carbs_g'] ?? json['carbs'], 0).toDouble(),
      sodiumMg: _num(json['sodium_mg'] ?? json['sodium'], 2000).round(),
      deficit: _num(json['deficit_kcal'] ?? json['deficit'], 0).toDouble(),
      reason: (json['reason']?.toString() ?? '').trim(),
    );
    suggestion.validate(sex: sex, weightKg: weightKg, bmr: bmr);
    return suggestion;
  }

  /// Rejects values that would produce an unsafe or nonsensical plan.
  ///
  /// The same checks run for fresh model output and for cached output, so a
  /// corrupted or stale cache can never bypass the BMR/sex floor.
  void validate({required String sex, required double weightKg, double? bmr}) {
    final floor = NutritionMath.calorieFloor(sex);
    final minIntake = bmr != null && bmr.isFinite && bmr > 0
        ? math.max(bmr, floor)
        : floor;
    if (!calories.isFinite || calories < minIntake || calories > 6000) {
      throw AiException('AI 给出的热量低于 BMR 或安全下限');
    }
    if (!proteinG.isFinite ||
        !fatG.isFinite ||
        !carbsG.isFinite ||
        proteinG < 0 ||
        fatG < 0 ||
        carbsG < 0) {
      throw AiException('AI 给出的宏量数值无效');
    }
    final safeWeight = weightKg.isFinite && weightKg > 0 ? weightKg : 1.0;
    if (proteinG > 3 * safeWeight || fatG > 2 * safeWeight) {
      throw AiException('AI 给出的蛋白质或脂肪过高');
    }
    if (carbsG < 80) {
      throw AiException('AI 给出的碳水过低');
    }
    final macroCalories = proteinG * 4 + fatG * 9 + carbsG * 4;
    final tolerance = math.max(60.0, calories * 0.08);
    if ((macroCalories - calories).abs() > tolerance) {
      throw AiException('AI 给出的宏量与热量不一致');
    }
    if (sodiumMg < 0 || sodiumMg > 10000) {
      throw AiException('AI 给出的钠目标无效');
    }
    if (!deficit.isFinite || deficit < 0 || deficit > 1000) {
      throw AiException('AI 给出的热量缺口无效');
    }
  }

  static num _num(dynamic value, num fallback) {
    if (value is num && value.isFinite) return value;
    if (value is String) {
      final parsed = num.tryParse(value.trim());
      if (parsed != null && parsed.isFinite) return parsed;
    }
    return fallback;
  }
}

/// Inputs the model needs to propose a plan. Kept as a plain value object so
/// prompt construction and parsing can be tested without a database.
class AiTargetContext {
  const AiTargetContext({
    required this.profile,
    required this.bmr,
    required this.bmrFromHealth,
    required this.activeCalories,
    required this.currentTarget,
    required this.currentDeficit,
    required this.history,
    required this.weights,
    required this.now,
  });

  final Profile profile;
  final double bmr;
  final bool bmrFromHealth;
  final double activeCalories;
  final Target? currentTarget;
  final double currentDeficit;
  final List<DaySummary> history;
  final List<WeightLog> weights;
  final DateTime now;

  int get age => NutritionMath.ageFromBirthYear(profile.birthYear);

  double get tdee => bmr + activeCalories;

  String toPrompt() {
    final cutoff = startOfDay(now).subtract(const Duration(days: 13));
    final logged = history
        .where((day) => day.isLogged && !day.day.isBefore(cutoff))
        .toList();
    final recentWeights = weights
        .where((weight) => !weight.loggedAt.isBefore(cutoff))
        .toList();
    final weightChange = recentWeights.length > 1
        ? recentWeights.last.weightKg - recentWeights.first.weightKg
        : null;
    final target = currentTarget;
    final targetIsUsable =
        target != null && target.carbsG >= 50 && target.calories >= bmr;

    return <String>[
      '资料：${profile.sex == 'male' ? '男' : '女'}，$age 岁，'
          '${profile.heightCm.toStringAsFixed(0)} cm，'
          '${profile.weightKg.toStringAsFixed(1)} kg，'
          '目标体重 ${profile.goalWeightKg.toStringAsFixed(1)} kg',
      '活动水平：${profile.activityLevel}，每周目标：'
          '${profile.weeklyRateKg.toStringAsFixed(2)} kg',
      '基础代谢：${bmr.round()} kcal/天'
          '（${bmrFromHealth ? 'Health Connect' : '公式估算'}）',
      '近 7 天活动消耗：${activeCalories.round()} kcal/天',
      'TDEE：${tdee.round()} kcal/天',
      '当前计划缺口：${currentDeficit.round()} kcal/天',
      '最低摄入：${NutritionMath.safeMinIntake(bmr: bmr, sex: profile.sex).round()} '
          'kcal/天（不得低于此值）',
      if (targetIsUsable)
        '当前目标：${target.calories} kcal，'
            '蛋白 ${target.proteinG.round()}g，'
            '脂肪 ${target.fatG.round()}g，'
            '碳水 ${target.carbsG.round()}g，'
            '钠 ${target.sodiumMg}mg',
      if (target != null && !targetIsUsable)
        '当前目标数值异常（碳水过低或低于基础代谢），不要参考它；'
            '请按基础代谢、活动消耗和历史记录重新安排。',
      '',
      '近 14 天饮食记录：',
      if (logged.isEmpty)
        '（暂无饮食记录）'
      else
        '日期 | 摄入kcal | 蛋白g | 脂肪g | 碳水g | 消耗kcal',
      for (final day in logged)
        '${dateKey(day.day)} | ${day.intake.round()} | '
            '${day.proteinG.round()} | ${day.fatG.round()} | '
            '${day.carbsG.round()} | ${day.burn.round()}',
      if (recentWeights.isNotEmpty) ...[
        '',
        '近 14 天体重：'
            '${recentWeights.map((w) => '${dateKey(w.loggedAt)} ${w.weightKg.toStringAsFixed(1)}kg').join('，')}',
        if (weightChange != null) '体重变化：${weightChange.toStringAsFixed(2)} kg',
      ],
      '',
      '请给出新的每日目标。',
    ].join('\n');
  }
}

/// Small persistence seam so target-cache tests do not need a Drift database.
abstract class TargetCache {
  Future<String?> read(String key);

  Future<void> write(String key, String value);
}

class SettingsTargetCache implements TargetCache {
  SettingsTargetCache(this._db);

  final AppDatabase _db;

  @override
  Future<String?> read(String key) => _db.getSetting(key);

  @override
  Future<void> write(String key, String value) => _db.setSetting(key, value);
}

/// Builds a daily target plan from the user's profile, measured BMR, activity
/// and recent history.
///
/// AI output is cached for the rest of the day. The cache signature contains
/// the profile and rounded BMR/activity but deliberately not today's meals:
/// recording food should not make the target jump while the user is editing
/// it. A changed profile, a different measured BMR or a new day triggers a
/// fresh estimate.
class TargetPlanService {
  TargetPlanService({required this.cache, required this.ai});

  final TargetCache cache;
  final AiService ai;

  static const _cacheVersion = 'v1';

  Future<TargetPlan> plan({
    required Profile profile,
    required HealthSummary? health,
    required double sevenDayActiveCalories,
    required List<DaySummary> history,
    required List<WeightLog> weights,
    required Target? currentTarget,
    required double currentDeficit,
    required AiConfig config,
    bool forceAi = false,
    DateTime? now,
  }) async {
    final at = now ?? DateTime.now();
    final measuredBmr = health?.hasBasalCalories == true
        ? health!.basalCalories
        : null;
    final bmr =
        measuredBmr ??
        NutritionMath.bmr(
          sex: profile.sex,
          weightKg: profile.weightKg,
          heightCm: profile.heightCm,
          age: NutritionMath.ageFromBirthYear(profile.birthYear),
        );
    final active = sevenDayActiveCalories > 0
        ? sevenDayActiveCalories
        : NutritionMath.estimatedActiveCalories(profile.activityLevel);
    final deficit = currentDeficit.clamp(0.0, 1000.0).toDouble();
    final localCalories = NutritionMath.safeCalorieTarget(
      tdee: bmr + active,
      deficit: deficit,
      sex: profile.sex,
      bmr: bmr,
    );
    final localMacros = NutritionMath.macrosFor(
      calories: localCalories,
      weightKg: profile.weightKg,
    );
    // The BMR floor can raise the target above expenditure - planned deficit.
    // Store the effective deficit so the saved plan and the target agree.
    final localDeficit = (bmr + active - localCalories)
        .clamp(0.0, 1000.0)
        .toDouble();
    final localPlan = TargetPlan(
      calories: localCalories,
      proteinG: localMacros.proteinG,
      fatG: localMacros.fatG,
      carbsG: localMacros.carbsG,
      sodiumMg: localMacros.sodiumMg,
      deficit: localDeficit,
      bmr: bmr,
      bmrFromHealth: measuredBmr != null,
      activeCalories: active,
      source: TargetPlanSource.local,
    );

    if (!config.isChatReady) return localPlan;

    final signature = _signature(
      profile: profile,
      bmr: bmr,
      active: active,
      now: at,
    );
    if (!forceAi) {
      final cached = await _readCache(signature, profile: profile, bmr: bmr);
      if (cached != null) {
        return _planFromSuggestion(
          cached,
          bmr: bmr,
          bmrFromHealth: measuredBmr != null,
          active: active,
          deficit: (bmr + active - cached.calories)
              .clamp(0.0, 1000.0)
              .toDouble(),
          source: TargetPlanSource.aiCache,
        );
      }
    }

    try {
      final context = AiTargetContext(
        profile: profile,
        bmr: bmr,
        bmrFromHealth: measuredBmr != null,
        activeCalories: active,
        currentTarget: currentTarget,
        currentDeficit: currentDeficit,
        history: history,
        weights: weights,
        now: at,
      );
      final content = await ai.chatCompletion(
        config: config,
        jsonMode: true,
        temperature: 0.2,
        maxTokens: 700,
        timeout: const Duration(seconds: 30),
        messages: <Map<String, dynamic>>[
          {'role': 'system', 'content': _systemPrompt},
          {'role': 'user', 'content': context.toPrompt()},
        ],
      );
      final suggestion = AiTargetSuggestion.parse(
        content,
        sex: profile.sex,
        weightKg: profile.weightKg,
        bmr: bmr,
      );
      await _writeCache(signature, suggestion, at);
      return _planFromSuggestion(
        suggestion,
        bmr: bmr,
        bmrFromHealth: measuredBmr != null,
        active: active,
        deficit: (bmr + active - suggestion.calories)
            .clamp(0.0, 1000.0)
            .toDouble(),
        source: TargetPlanSource.ai,
      );
    } on AiException catch (e) {
      return localPlan.withError(e.message);
    } catch (e) {
      return localPlan.withError('AI 估算失败：$e');
    }
  }

  TargetPlan _planFromSuggestion(
    AiTargetSuggestion suggestion, {
    required double bmr,
    required bool bmrFromHealth,
    required double active,
    required double deficit,
    required TargetPlanSource source,
  }) => TargetPlan(
    calories: suggestion.calories,
    proteinG: suggestion.proteinG,
    fatG: suggestion.fatG,
    carbsG: suggestion.carbsG,
    sodiumMg: suggestion.sodiumMg,
    deficit: deficit,
    bmr: bmr,
    bmrFromHealth: bmrFromHealth,
    activeCalories: active,
    source: source,
    reason: suggestion.reason.isEmpty ? null : suggestion.reason,
  );

  String _signature({
    required Profile profile,
    required double bmr,
    required double active,
    required DateTime now,
  }) => <String>[
    _cacheVersion,
    dateKey(now),
    profile.sex,
    profile.birthYear.toString(),
    profile.heightCm.toStringAsFixed(1),
    profile.weightKg.toStringAsFixed(1),
    profile.goalWeightKg.toStringAsFixed(1),
    profile.activityLevel,
    profile.weeklyRateKg.toStringAsFixed(2),
    (bmr / 10).round().toString(),
    (active / 50).round().toString(),
  ].join('|');

  Future<AiTargetSuggestion?> _readCache(
    String signature, {
    required Profile profile,
    required double bmr,
  }) async {
    final stored = await cache.read(SettingsKeys.aiTargetsSignature);
    if (stored != signature) return null;
    final raw = await cache.read(SettingsKeys.aiTargetsCache);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return AiTargetSuggestion.fromJson(
        decoded,
        sex: profile.sex,
        weightKg: profile.weightKg,
        bmr: bmr,
      );
    } on FormatException {
      return null;
    }
  }

  Future<void> _writeCache(
    String signature,
    AiTargetSuggestion suggestion,
    DateTime now,
  ) async {
    await cache.write(SettingsKeys.aiTargetsSignature, signature);
    await cache.write(
      SettingsKeys.aiTargetsCache,
      jsonEncode(suggestion.toJson()),
    );
    await cache.write(SettingsKeys.aiTargetsUpdatedAt, now.toIso8601String());
  }

  static const _systemPrompt = '''
你是轻卡的营养规划助手。根据用户资料、基础代谢、活动消耗和历史记录，给出可持续的每日营养目标。
只输出一个 JSON 对象，不要 markdown，不要思考过程。
输出格式：
{"calories":2200,"protein_g":165,"fat_g":70,"carbs_g":240,"sodium_mg":2000,"deficit_kcal":500,"reason":"一句话说明依据"}
要求：
- calories 为每日摄入目标，必须不低于安全下限（男 1500 / 女 1200），且已提供基础代谢时不得低于基础代谢；在 TDEE 基础上留出合理缺口。
- protein_g 建议 1.2-2.2 g/kg 体重；fat_g 建议 0.6-1.0 g/kg；carbs_g 取剩余热量且不少于 80g；三者热量之和与 calories 的误差不超过 5%。
- sodium_mg 在 1500-2500 之间；deficit_kcal 在 0-1000 之间，通常 300-500。
- 若提供了当前目标，参考历史记录保持稳定：除非记录明显支持调整，否则与当前目标差异不要超过 10%。
- 不要推荐极端低碳水、极低热量或快速减重；优先保证蛋白质和可持续性。
- reason 用一句中文说明依据，不要包含医疗诊断。
- 不要输出任何 JSON 以外的文字。''';
}
