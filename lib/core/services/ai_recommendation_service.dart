import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import '../db/app_database.dart';
import '../models/models.dart';
import '../utils/dates.dart';
import '../utils/nutrition.dart';
import 'ai_service.dart';
import 'recommendation_engine.dart';

/// Result of one AI recommendation attempt.
///
/// [recommendations] is null when the request was skipped (no config, key or
/// quota) or failed. [error] is only set for a real request or parse failure,
/// so the caller can show one notice while falling back to the local engine.
class AiRecommendationOutcome {
  const AiRecommendationOutcome({this.recommendations, this.error});

  final List<MealRecommendation>? recommendations;
  final String? error;
}

/// Asks the configured chat model for next-meal plans and rebuilds every
/// nutrition number locally from the food library.
class AiRecommendationService {
  AiRecommendationService(this.ai);

  final AiService ai;

  static const _maxCacheEntries = 24;
  static const _maxCandidates = 60;
  static const _maxGroups = 3;
  static const _maxItemsPerGroup = 4;

  /// Caches successful and failed attempts so the same day/meal/macro
  /// snapshot never hits the network twice. See [_cacheKey].
  final Map<String, AiRecommendationOutcome> _cache = {};

  Future<AiRecommendationOutcome> recommend({
    required AiConfig config,
    required AppDatabase db,
    required List<Food> foods,
    required DayTotals totals,
    required MacroTargets targets,
    required DateTime now,
    required int seed,
    required Set<String> avoid,
  }) async {
    if (!config.isChatReady) return const AiRecommendationOutcome();

    final mealType = mealTypeForTime(now);
    final candidates = RecommendationEngine.candidatesForMeal(
      foods: foods,
      mealType: mealType,
      avoid: avoid,
    ).where((food) => food.category != '调味').take(_maxCandidates).toList();
    if (candidates.isEmpty) return const AiRecommendationOutcome();

    final remainingCalories = targets.calories - totals.calories;
    final remainingProtein = targets.proteinG - totals.proteinG;
    final key = _cacheKey(
      now: now,
      mealType: mealType,
      remainingCalories: remainingCalories,
      remainingProtein: remainingProtein,
      seed: seed,
      avoid: avoid,
      candidates: candidates,
    );
    final cached = _cache[key];
    if (cached != null) return cached;

    try {
      if (!await ai.hasQuotaRemaining(config, db)) {
        return const AiRecommendationOutcome();
      }
      final content = await ai.chatCompletion(
        config: config,
        messages: _messages(
          mealType: mealType,
          now: now,
          targets: targets,
          totals: totals,
          remainingCalories: remainingCalories,
          remainingProtein: remainingProtein,
          avoid: avoid,
          candidates: candidates,
        ),
        db: db,
        maxTokens: 900,
        jsonMode: true,
        timeout: const Duration(seconds: 14),
      );
      final recommendations = parse(content, foods);
      if (recommendations == null || recommendations.isEmpty) {
        return _remember(
          key,
          const AiRecommendationOutcome(error: 'AI 返回的推荐无法使用，已使用本地推荐'),
        );
      }
      try {
        await ai.recordAiRequest(db);
      } catch (e) {
        // A quota counter write must not throw away an otherwise good result.
        debugPrint('ai recommendation quota record failed: $e');
      }
      return _remember(
        key,
        AiRecommendationOutcome(recommendations: recommendations),
      );
    } on AiException catch (e) {
      debugPrint('ai recommendation failed: $e');
      return _remember(key, AiRecommendationOutcome(error: e.message));
    } on TimeoutException catch (e) {
      debugPrint('ai recommendation timed out: $e');
      return _remember(
        key,
        const AiRecommendationOutcome(error: 'AI 请求超时，已使用本地推荐'),
      );
    } catch (e) {
      debugPrint('ai recommendation unavailable: $e');
      return _remember(
        key,
        const AiRecommendationOutcome(error: 'AI 推荐暂时不可用，已使用本地推荐'),
      );
    }
  }

  /// Parses the model response. Only food ids that exist in [foods] survive
  /// and every nutrient is recomputed from the food's per-100g values.
  static List<MealRecommendation>? parse(String content, List<Food> foods) {
    final jsonText = _extractJsonText(content);
    if (jsonText == null) return null;
    dynamic json;
    try {
      json = jsonDecode(jsonText);
    } on FormatException {
      return null;
    }
    if (json is! Map) return null;
    final rawGroups = json['recommendations'];
    if (rawGroups is! List) return null;

    final foodById = {for (final food in foods) food.id: food};
    final results = <MealRecommendation>[];
    for (final rawGroup in rawGroups) {
      if (results.length >= _maxGroups) break;
      if (rawGroup is! Map) continue;
      final rawItems = rawGroup['items'];
      if (rawItems is! List) continue;

      final items = <RecommendedItem>[];
      final usedIds = <String>{};
      for (final rawItem in rawItems) {
        if (items.length >= _maxItemsPerGroup) break;
        if (rawItem is! Map) continue;
        final id = rawItem['food_id']?.toString().trim();
        if (id == null || id.isEmpty) continue;
        final food = foodById[id];
        if (food == null) continue;
        if (!usedIds.add(id)) continue;

        var grams = _num(rawItem['grams'], food.defaultPortionGrams).toDouble();
        if (!grams.isFinite) grams = food.defaultPortionGrams;
        grams = grams.clamp(20.0, 600.0).toDouble();
        items.add(_item(food, grams));
      }
      if (items.length < 2) continue;

      var calories = 0.0;
      var protein = 0.0;
      var fat = 0.0;
      var carbs = 0.0;
      var sodium = 0.0;
      for (final item in items) {
        calories += item.calories;
        protein += item.proteinG;
        fat += item.fatG;
        carbs += item.carbsG;
        sodium += item.sodiumMg;
      }
      results.add(
        MealRecommendation(
          title: _cleanText(
            rawGroup['title'],
            maxRunes: 12,
            fallback: _defaultTitle(results.length),
          ),
          reason: _cleanText(
            rawGroup['reason'],
            maxRunes: 30,
            fallback: '按剩余额度搭配，优先补蛋白',
          ),
          items: items,
          calories: calories,
          proteinG: protein,
          fatG: fat,
          carbsG: carbs,
          sodiumMg: sodium,
          tag: _cleanText(rawGroup['tag'], maxRunes: 6, fallback: 'AI'),
          fromAi: true,
        ),
      );
    }
    if (results.isEmpty) return null;
    return results;
  }

  List<Map<String, dynamic>> _messages({
    required String mealType,
    required DateTime now,
    required MacroTargets targets,
    required DayTotals totals,
    required double remainingCalories,
    required double remainingProtein,
    required Set<String> avoid,
    required List<Food> candidates,
  }) {
    final sortedAvoid =
        avoid
            .map((token) => token.trim())
            .where((token) => token.isNotEmpty)
            .toList()
          ..sort();
    final payload = <String, dynamic>{
      'meal': mealType,
      'meal_label': mealTypeLabel(mealType),
      'time': formatTime(now),
      'target': _macroMap(
        calories: targets.calories,
        proteinG: targets.proteinG,
        fatG: targets.fatG,
        carbsG: targets.carbsG,
        sodiumMg: targets.sodiumMg,
      ),
      'intake': _macroMap(
        calories: totals.calories,
        proteinG: totals.proteinG,
        fatG: totals.fatG,
        carbsG: totals.carbsG,
        sodiumMg: totals.sodiumMg,
      ),
      'remaining': _macroMap(
        calories: remainingCalories,
        proteinG: remainingProtein,
        fatG: targets.fatG - totals.fatG,
        carbsG: targets.carbsG - totals.carbsG,
        sodiumMg: targets.sodiumMg - totals.sodiumMg,
      ),
      'avoid': sortedAvoid,
      'candidates': [
        for (final food in candidates)
          {
            'food_id': food.id,
            'name': food.name,
            'category': food.category,
            'calories_per_100g': _round1(food.caloriesPer100g),
            'protein_per_100g': _round1(food.proteinPer100g),
            'fat_per_100g': _round1(food.fatPer100g),
            'carbs_per_100g': _round1(food.carbsPer100g),
            'sodium_per_100g': _round1(food.sodiumPer100g),
            'default_portion_grams': _round1(food.defaultPortionGrams),
          },
      ],
    };
    return [
      {'role': 'system', 'content': _systemPrompt},
      {'role': 'user', 'content': jsonEncode(payload)},
    ];
  }

  String _cacheKey({
    required DateTime now,
    required String mealType,
    required double remainingCalories,
    required double remainingProtein,
    required int seed,
    required Set<String> avoid,
    required List<Food> candidates,
  }) {
    final sortedAvoid =
        avoid
            .map((token) => token.trim().toLowerCase())
            .where((token) => token.isNotEmpty)
            .toList()
          ..sort();
    final foodIds = candidates.map((food) => food.id).join(',');
    return [
      dateKey(now),
      mealType,
      '${(remainingCalories / 50).round()}',
      '${(remainingProtein / 5).round()}',
      '$seed',
      sortedAvoid.join('|'),
      foodIds,
    ].join('#');
  }

  AiRecommendationOutcome _remember(
    String key,
    AiRecommendationOutcome outcome,
  ) {
    _cache[key] = outcome;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    return outcome;
  }

  static RecommendedItem _item(Food food, double grams) {
    final ratio = grams / 100;
    return RecommendedItem(
      food: food,
      grams: grams,
      calories: food.caloriesPer100g * ratio,
      proteinG: food.proteinPer100g * ratio,
      fatG: food.fatPer100g * ratio,
      carbsG: food.carbsPer100g * ratio,
      sodiumMg: food.sodiumPer100g * ratio,
    );
  }

  static String _defaultTitle(int index) => switch (index) {
    0 => '主推荐',
    1 => '替换 2',
    _ => '替换 3',
  };

  static String _cleanText(
    dynamic value, {
    required int maxRunes,
    required String fallback,
  }) {
    if (value is! String) return fallback;
    final cleaned = value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    if (cleaned.isEmpty) return fallback;
    final runes = cleaned.runes.toList();
    if (runes.length <= maxRunes) return cleaned;
    return String.fromCharCodes(runes.take(maxRunes));
  }

  static String? _extractJsonText(String content) {
    var text = content.trim();
    if (text.startsWith('```')) {
      text = text.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      text = text.replaceFirst(RegExp(r'\s*```$'), '');
    }
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    return text.substring(start, end + 1);
  }

  static Map<String, dynamic> _macroMap({
    required num calories,
    required num proteinG,
    required num fatG,
    required num carbsG,
    required num sodiumMg,
  }) => {
    'calories': _round1(calories),
    'protein_g': _round1(proteinG),
    'fat_g': _round1(fatG),
    'carbs_g': _round1(carbsG),
    'sodium_mg': _round1(sodiumMg),
  };

  static double _round1(num value) => (value * 10).roundToDouble() / 10;

  static num _num(dynamic value, num fallback) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value) ?? fallback;
    return fallback;
  }

  static const _systemPrompt = '''
你是「轻卡」的下一餐搭配助手，只输出一个 JSON 对象，不要 markdown，不要思考过程。
根据候选食物、剩余热量和蛋白质，给出 3 组下一餐搭配，每组 2-4 种食物。
输出格式：
{"recommendations":[{"title":"主推荐","reason":"蛋白质还差 38g，优先补蛋白","tag":"即食","items":[{"food_id":"xxx","grams":260}]}]}
要求：
- 只能使用候选列表中存在的 food_id，不得编造食物；同一组内 food_id 不重复。
- 优先补足蛋白质，并让整组热量贴近剩余热量。
- title 依次为主推荐、替换 2、替换 3；tag 用 即食 或 需做。
- reason 用中文，不超过 30 字，说明搭配理由，不罗列营养数值。
- grams 是可食部分克数，取值 20-600。
- 不输出任何 JSON 以外的文字。''';
}
