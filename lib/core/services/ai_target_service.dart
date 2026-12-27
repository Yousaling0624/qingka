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
    required this.activeFromHealth,
    required this.source,
    this.requestedDeficit,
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

  /// True when [activeCalories] is a measured complete-day average from
  /// Health Connect; false when it comes from the profile activity level.
  final bool activeFromHealth;
  final TargetPlanSource source;

  /// Deficit the user asked for. When the safety floor clamped it the
  /// effective [deficit] is lower.
  final double? requestedDeficit;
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

  /// True when the safety floor forced the effective deficit below the
  /// requested one.
  bool get deficitAdjusted =>
      requestedDeficit != null && deficit < requestedDeficit! - 1;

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
    activeFromHealth: activeFromHealth,
    source: source,
    requestedDeficit: requestedDeficit,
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
    double? tdee,
  }) {
    final json = AiService.decodeJsonObject(content);
    if (json == null) {
      throw AiException('无法解析 AI 目标，请稍后重试');
    }
    final raw = json['targets'] is Map ? json['targets'] as Map : json;
    return _fromMap(raw, sex: sex, weightKg: weightKg, tdee: tdee);
  }

  static AiTargetSuggestion? fromJson(
    Map<String, dynamic> json, {
    required String sex,
    required double weightKg,
    double? tdee,
  }) {
    try {
      return _fromMap(json, sex: sex, weightKg: weightKg, tdee: tdee);
    } on AiException {
      return null;
    }
  }

  static AiTargetSuggestion _fromMap(
    Map<dynamic, dynamic> json, {
    required String sex,
    required double weightKg,
    double? tdee,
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
    suggestion.validate(sex: sex, weightKg: weightKg, tdee: tdee);
    return suggestion;
  }

  /// Rejects values that would produce an unsafe or nonsensical plan.
  ///
  /// The same checks run for fresh model output and for cached output, so a
  /// corrupted or stale cache can never bypass the sex-specific absolute
  /// floor. When [tdee] is provided the deficit must also agree with
  /// `tdee - calories`: the deficit is the model's decision, but it has to
  /// describe the same plan as the calorie target. Intake may be below BMR;
  /// only the 1200/1500 kcal absolute floor is enforced.
  void validate({required String sex, required double weightKg, double? tdee}) {
    final minIntake = NutritionMath.calorieFloor(sex);
    if (!calories.isFinite || calories < minIntake) {
      throw AiException('AI 给出的热量低于安全下限');
    }
    if (calories > 6000) {
      throw AiException('AI 给出的热量超出合理范围');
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
    if (tdee != null && tdee.isFinite && tdee > 0) {
      final expected = tdee - calories;
      // The saved calorie target and the saved planned deficit must describe
      // the same plan; otherwise the home budget (TDEE - deficit) drifts away
      // from the target row. Allow only integer-rounding slack.
      final deficitTolerance = math.max(30.0, tdee * 0.01);
      if ((deficit - expected).abs() > deficitTolerance) {
        throw AiException('AI 给出的缺口与热量目标不一致');
      }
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
    required this.activeFromHealth,
    required this.currentTarget,
    required this.currentDeficit,
    required this.history,
    required this.weights,
    required this.now,
    this.weeklyRateKg,
  });

  final Profile profile;
  final double bmr;
  final bool bmrFromHealth;
  final double activeCalories;
  final bool activeFromHealth;
  final Target? currentTarget;
  final double currentDeficit;
  final List<DaySummary> history;
  final List<WeightLog> weights;
  final DateTime now;

  /// Weekly weight-loss rate chosen on the targets page. Defaults to the
  /// profile's saved rate when omitted.
  final double? weeklyRateKg;

  int get age => NutritionMath.ageFromBirthYear(profile.birthYear, now: now);

  double get tdee => bmr + activeCalories;

  double get effectiveWeeklyRateKg => weeklyRateKg ?? profile.weeklyRateKg;

  double get weeklyDeficit =>
      NutritionMath.dailyDeficitFromWeeklyRate(effectiveWeeklyRateKg);

  /// Daily deficit the user explicitly asked for (0 means no planned deficit).
  double get requestedDeficit => currentDeficit.isFinite
      ? currentDeficit.clamp(0.0, 1000.0).toDouble()
      : 0;

  /// Intake target computed from [requestedDeficit] with the absolute safety
  /// floor applied. The model must plan around this number.
  double get targetCalories => NutritionMath.calorieBudget(
    tdee: tdee,
    deficit: requestedDeficit,
    sex: profile.sex,
  );

  /// Effective deficit after the safety floor, matching [targetCalories].
  double get targetDeficit =>
      (tdee - targetCalories).clamp(0.0, 1000.0).toDouble();

  /// Largest deficit that still keeps the calorie target at or above the
  /// sex-specific absolute floor. BMR is not a floor: intake may go below it,
  /// with the rest of the deficit coming from activity.
  double get maxFeasibleDeficit =>
      math.max(0.0, tdee - NutritionMath.calorieFloor(profile.sex));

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
    final minIntake = NutritionMath.calorieFloor(profile.sex);
    // A current target is usable unless it is below the absolute floor or has
    // a pathological macro split. Targets below BMR are valid under the
    // current policy, so they are no longer treated as anomalous.
    final targetIsUsable =
        target != null && target.carbsG >= 50 && target.calories >= minIntake;

    return <String>[
      '资料：${profile.sex == 'male' ? '男' : '女'}，$age 岁，'
          '${profile.heightCm.toStringAsFixed(0)} cm，'
          '${profile.weightKg.toStringAsFixed(1)} kg，'
          '目标体重 ${profile.goalWeightKg.toStringAsFixed(1)} kg',
      '活动水平：${_activityLabel(profile.activityLevel)}，每周减重目标：'
          '${effectiveWeeklyRateKg.abs().toStringAsFixed(2)} kg/周',
      '基础代谢：${bmr.round()} kcal/天'
          '（${bmrFromHealth ? 'Health Connect' : '公式估算'}）',
      '近 7 天活动消耗：${activeCalories.round()} kcal/天'
          '（${activeFromHealth ? 'Health Connect 完整日均' : '按活动水平估算'}）',
      'TDEE：${tdee.round()} kcal/天',
      '每周目标对应缺口：${weeklyDeficit.round()} kcal/天',
      '可执行缺口上限：${maxFeasibleDeficit.round()} kcal/天'
          '（目标摄入不得低于安全下限）',
      '用户设定每日缺口：${requestedDeficit.round()} kcal/天'
          '（本次必须采用；0 表示不预设缺口）',
      '本次目标摄入：${targetCalories.round()} kcal/天，'
          '计划缺口：${targetDeficit.round()} kcal/天'
          '（已按安全下限和可执行缺口上限校正）',
      '最低摄入：${minIntake.round()} kcal/天'
          '（男 1500 / 女 1200 的绝对安全下限；可以低于 BMR）',
      if (targetIsUsable)
        '当前目标：${target.calories} kcal，'
            '蛋白 ${target.proteinG.round()}g，'
            '脂肪 ${target.fatG.round()}g，'
            '碳水 ${target.carbsG.round()}g，'
            '钠 ${target.sodiumMg}mg',
      if (target != null && !targetIsUsable)
        '当前目标数值异常（碳水过低或低于安全下限），'
            '不要参考它；请按 TDEE、每周目标和历史记录重新安排。',
      '',
      '近 14 天饮食记录：',
      if (logged.isEmpty)
        '（暂无饮食记录）'
      else
        '日期 | 摄入kcal | 蛋白g | 脂肪g | 碳水g | 消耗kcal',
      for (final day in logged)
        '${dateKey(day.day)} | ${day.intake.round()} | '
            '${day.proteinG.round()} | ${day.fatG.round()} | '
            '${day.carbsG.round()} | ${(bmr + day.activeCalories).round()}',
      if (recentWeights.isNotEmpty) ...[
        '',
        '近 14 天体重：'
            '${recentWeights.map((w) => '${dateKey(w.loggedAt)} ${w.weightKg.toStringAsFixed(1)}kg').join('，')}',
        if (weightChange != null) '体重变化：${weightChange.toStringAsFixed(2)} kg',
      ],
      '',
      '请严格使用“本次目标摄入”和“计划缺口”作为 calories 和 deficit_kcal，不要改用每周目标对应缺口。',
    ].join('\n');
  }
}

String _activityLabel(String level) => switch (level) {
  'sedentary' => '久坐',
  'light' => '轻度活动',
  'moderate' => '中度活动',
  'active' => '活跃',
  _ => level,
};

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
  TargetPlanService({
    required this.cache,
    required this.ai,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final TargetCache cache;
  final AiService ai;
  final DateTime Function() _clock;

  static const _cacheVersion = 'v4';

  Future<TargetPlan> plan({
    required Profile profile,
    required HealthSummary? health,
    required double sevenDayActiveCalories,
    required List<DaySummary> history,
    required List<WeightLog> weights,
    required Target? currentTarget,
    required double currentDeficit,
    required AiConfig config,
    double? weeklyRateKg,
    bool forceAi = false,
    DateTime? now,
  }) async {
    final at = now ?? _clock();
    final measuredBmr = health?.hasBasalCalories == true
        ? health!.basalCalories
        : null;
    final bmr =
        measuredBmr ??
        NutritionMath.bmr(
          sex: profile.sex,
          weightKg: profile.weightKg,
          heightCm: profile.heightCm,
          age: NutritionMath.ageFromBirthYear(profile.birthYear, now: at),
        );
    // Only a complete-day average is allowed to drive the plan. The screen
    // passes 0 when Health Connect has fewer than three complete days, so a
    // half-finished day (e.g. 52 kcal at 11:00) cannot collapse TDEE onto BMR.
    final activeFromHealth =
        sevenDayActiveCalories.isFinite && sevenDayActiveCalories > 0;
    final active = activeFromHealth
        ? sevenDayActiveCalories
        : NutritionMath.estimatedActiveCalories(profile.activityLevel);
    final tdee = bmr + active;
    final deficit = currentDeficit.clamp(0.0, 1000.0).toDouble();
    final localCalories = NutritionMath.safeCalorieTarget(
      tdee: tdee,
      deficit: deficit,
      sex: profile.sex,
    );
    final localMacros = NutritionMath.macrosFor(
      calories: localCalories,
      weightKg: profile.weightKg,
    );
    // The absolute floor can raise the target above expenditure - planned
    // deficit. Store the effective deficit so the saved plan and the target
    // agree.
    final localDeficit = (tdee - localCalories).clamp(0.0, 1000.0).toDouble();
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
      activeFromHealth: activeFromHealth,
      source: TargetPlanSource.local,
      requestedDeficit: deficit,
    );

    if (!config.isChatReady) return localPlan;

    final effectiveWeeklyRate = weeklyRateKg ?? profile.weeklyRateKg;
    final signature = _signature(
      profile: profile,
      bmr: bmr,
      active: active,
      activeFromHealth: activeFromHealth,
      currentDeficit: deficit,
      weeklyRateKg: effectiveWeeklyRate,
      now: at,
    );
    if (!forceAi) {
      final cached = await _readCache(signature, profile: profile, tdee: tdee);
      if (cached != null) {
        try {
          final aligned = _alignSuggestion(
            cached,
            targetCalories: localCalories,
            targetDeficit: localDeficit,
            profile: profile,
            tdee: tdee,
          );
          return _planFromSuggestion(
            aligned,
            bmr: bmr,
            bmrFromHealth: measuredBmr != null,
            activeFromHealth: activeFromHealth,
            active: active,
            source: TargetPlanSource.aiCache,
            requestedDeficit: deficit,
          );
        } on AiException {
          // A stale cache that can no longer be aligned falls through to AI.
        }
      }
    }

    try {
      final context = AiTargetContext(
        profile: profile,
        bmr: bmr,
        bmrFromHealth: measuredBmr != null,
        activeCalories: active,
        activeFromHealth: activeFromHealth,
        currentTarget: currentTarget,
        currentDeficit: currentDeficit,
        history: history,
        weights: weights,
        now: at,
        weeklyRateKg: effectiveWeeklyRate,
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
        tdee: tdee,
      );
      final aligned = _alignSuggestion(
        suggestion,
        targetCalories: localCalories,
        targetDeficit: localDeficit,
        profile: profile,
        tdee: tdee,
      );
      await _writeCache(signature, aligned, at);
      return _planFromSuggestion(
        aligned,
        bmr: bmr,
        bmrFromHealth: measuredBmr != null,
        activeFromHealth: activeFromHealth,
        active: active,
        source: TargetPlanSource.ai,
        requestedDeficit: deficit,
      );
    } on AiException catch (e) {
      return localPlan.withError(e.message);
    } catch (e) {
      return localPlan.withError('AI 计划失败：$e');
    }
  }

  /// Forces the model's plan onto the calorie target derived from the user's
  /// requested deficit. The model may still choose the macro split and reason,
  /// but it cannot silently replace the deficit with the weekly-rate default.
  AiTargetSuggestion _alignSuggestion(
    AiTargetSuggestion suggestion, {
    required int targetCalories,
    required double targetDeficit,
    required Profile profile,
    required double tdee,
  }) {
    final sameCalories = suggestion.calories == targetCalories;
    final sameDeficit = (suggestion.deficit - targetDeficit).abs() <= 1;
    if (sameCalories && sameDeficit) return suggestion;
    final scaled = NutritionMath.scaleMacros(
      MacroTargets(
        calories: suggestion.calories,
        proteinG: suggestion.proteinG,
        fatG: suggestion.fatG,
        carbsG: suggestion.carbsG,
        sodiumMg: suggestion.sodiumMg,
      ),
      targetCalories,
    );
    final baseReason = suggestion.reason.trim();
    final note = '已按你设定的每日缺口 ${targetDeficit.round()} kcal 校正';
    final aligned = AiTargetSuggestion(
      calories: targetCalories,
      proteinG: scaled.proteinG,
      fatG: scaled.fatG,
      carbsG: scaled.carbsG,
      sodiumMg: suggestion.sodiumMg,
      deficit: targetDeficit,
      reason: baseReason.isEmpty ? note : '$baseReason（$note）',
    );
    aligned.validate(sex: profile.sex, weightKg: profile.weightKg, tdee: tdee);
    return aligned;
  }

  TargetPlan _planFromSuggestion(
    AiTargetSuggestion suggestion, {
    required double bmr,
    required bool bmrFromHealth,
    required bool activeFromHealth,
    required double active,
    required TargetPlanSource source,
    required double requestedDeficit,
  }) => TargetPlan(
    calories: suggestion.calories,
    proteinG: suggestion.proteinG,
    fatG: suggestion.fatG,
    carbsG: suggestion.carbsG,
    sodiumMg: suggestion.sodiumMg,
    deficit: suggestion.deficit,
    bmr: bmr,
    bmrFromHealth: bmrFromHealth,
    activeCalories: active,
    activeFromHealth: activeFromHealth,
    source: source,
    requestedDeficit: requestedDeficit,
    reason: suggestion.reason.isEmpty ? null : suggestion.reason,
  );

  String _signature({
    required Profile profile,
    required double bmr,
    required double active,
    required bool activeFromHealth,
    required double currentDeficit,
    required double weeklyRateKg,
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
    weeklyRateKg.toStringAsFixed(2),
    (bmr / 10).round().toString(),
    (active / 50).round().toString(),
    activeFromHealth ? 'hc' : 'est',
    (currentDeficit / 10).round().toString(),
  ].join('|');

  Future<AiTargetSuggestion?> _readCache(
    String signature, {
    required Profile profile,
    required double tdee,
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
        tdee: tdee,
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
你是轻卡的营养规划助手。根据用户资料、基础代谢、活动消耗、每周目标、当前计划和历史记录，在用户设定的每日缺口和目标摄入内安排可持续的每日营养计划。
只输出一个 JSON 对象，不要 markdown，不要思考过程。
输出格式：
{"calories":2415,"protein_g":165,"fat_g":75,"carbs_g":262,"sodium_mg":2000,"deficit_kcal":400,"reason":"一句话说明依据"}
要求：
- calories 必须等于用户消息中的“本次目标摄入”，不得自行更改；必须不低于男 1500 / 女 1200 kcal 的绝对安全下限；可以低于 BMR，此时缺口由饮食和活动共同创造，不要因为低于 BMR 就抬高 calories。
- deficit_kcal 必须等于用户消息中的“计划缺口”，必须等于 TDEE − calories（允许 ±1% 或 ±30 kcal 的取整误差），且不得超过“可执行缺口上限”。
- 用户设定的每日缺口优先于每周目标对应缺口：即使两者不同，也必须采用用户设定的目标摄入和计划缺口，绝不要改回每周目标对应缺口。“本次目标摄入”和“计划缺口”已经按安全下限与可执行上限校正，直接采用。
- protein_g 建议 1.2-2.2 g/kg 体重；fat_g 建议 0.6-1.0 g/kg；carbs_g 取剩余热量且不少于 80g；三者热量之和与 calories 的误差不超过 5%。
- sodium_mg 在 1500-2500 之间。
- 当前目标仅作参考：若它与本次算出的缺口和热量一致，可保持稳定；若冲突，按本次计算重新安排。提示当前目标异常时完全忽略它。
- 不要推荐极端低碳水、极低热量或快速减重；优先保证蛋白质和可持续性。
- reason 用一句中文说明依据（包括缺口为何取该值），不要包含医疗诊断。
- 不要输出任何 JSON 以外的文字。''';
}
