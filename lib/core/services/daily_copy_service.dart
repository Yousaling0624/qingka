import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import '../models/models.dart';
import '../utils/dates.dart';
import 'ai_service.dart';

/// Aggregated, privacy-safe context for the home daily copy.
class DailyCopyContext {
  const DailyCopyContext({
    required this.now,
    required this.usageDays,
    required this.remainingCalories,
    required this.remainingProteinG,
    required this.fastingLabel,
    required this.weightChange7d,
    required this.entryCount,
  });

  final DateTime now;
  final int usageDays;
  final double remainingCalories;
  final double remainingProteinG;
  final String fastingLabel;
  final double? weightChange7d;
  final int entryCount;
}

/// Produces the home greeting/tip, either from the chat model or from a
/// deterministic offline fallback. Never writes settings; the provider caches.
class DailyCopyService {
  DailyCopyService(this.ai);

  final AiService ai;

  static const _maxGreetingRunes = 14;
  static const _maxTipRunes = 36;

  /// Cache key for the AI copy.
  ///
  /// The copy is only reused while every input that shapes it is unchanged:
  /// the calendar day, the time-of-day greeting, and the logged intake. A new
  /// meal therefore invalidates yesterday's "今天还没记录" tip and triggers one
  /// fresh request, while rebuilds with identical data stay on the cache.
  static String signature(DailyCopyContext context) => [
    dateKey(context.now),
    _periodLabel(context.now.hour),
    context.entryCount,
    context.remainingCalories.round(),
    context.remainingProteinG.round(),
  ].join('|');

  /// Deterministic copy shown immediately, even with AI enabled.
  static DailyCopy fallback(DailyCopyContext context) {
    final greeting = _greetingFor(context.now.hour);
    final mealLabel = mealTypeLabel(mealTypeForTime(context.now));
    final String tip;
    if (context.remainingProteinG > 50) {
      tip = '蛋白质还差 ${context.remainingProteinG.round()}g，接下来每餐都补一份肉蛋豆奶。';
    } else if (context.remainingProteinG > 10) {
      tip =
          '蛋白质还差 ${context.remainingProteinG.round()}g，'
          '${mealLabel == '加餐' ? '加餐选酸奶或豆制品' : '$mealLabel加一份鸡胸或豆腐'}。';
    } else if (context.remainingCalories < 0) {
      tip = '今天已超过目标，晚些散步一会儿就好。';
    } else {
      tip = '按自己的节奏记录，今天也在稳步前进。';
    }
    return DailyCopy(greeting: greeting, tip: _truncate(tip, _maxTipRunes));
  }

  /// Returns null unless both lines are short, single-line and safe.
  static DailyCopy? parse(String content) {
    final jsonText = _extractJsonText(content);
    if (jsonText == null) return null;
    dynamic json;
    try {
      json = jsonDecode(jsonText);
    } on FormatException {
      return null;
    }
    if (json is! Map) return null;
    final rawGreeting = json['greeting'];
    final rawTip = json['tip'];
    if (rawGreeting is! String || rawTip is! String) return null;
    if (rawGreeting.contains('\n') ||
        rawGreeting.contains('\r') ||
        rawTip.contains('\n') ||
        rawTip.contains('\r')) {
      return null;
    }

    final greeting = rawGreeting.trim();
    final tip = rawTip.trim();
    if (greeting.isEmpty || tip.isEmpty) return null;
    if (greeting.runes.length > _maxGreetingRunes ||
        tip.runes.length > _maxTipRunes) {
      return null;
    }
    if (!isSafe(greeting) || !isSafe(tip)) return null;
    return DailyCopy(greeting: greeting, tip: tip, fromAi: true);
  }

  /// Rejects obvious medical claims, weight-loss promises and body shaming.
  static bool isSafe(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    for (final word in _unsafeWords) {
      if (trimmed.contains(word)) return false;
    }
    return true;
  }

  Future<DailyCopy?> generate({
    required AiConfig config,
    required DailyCopyContext context,
  }) async {
    if (!config.isChatReady) return null;
    try {
      final nextMeal = mealTypeForTime(context.now);
      final payload = <String, dynamic>{
        'period': _periodLabel(context.now.hour),
        'meal': nextMeal,
        'meal_label': mealTypeLabel(nextMeal),
        'usage_days': context.usageDays,
        'remaining_calories': context.remainingCalories.round(),
        'remaining_protein_g': context.remainingProteinG.round(),
        'fasting_status': context.fastingLabel,
        'weight_change_7d_kg': context.weightChange7d == null
            ? null
            : (context.weightChange7d! * 10).roundToDouble() / 10,
        'entries_today': context.entryCount,
      };
      final content = await ai.chatCompletion(
        config: config,
        messages: [
          {'role': 'system', 'content': _systemPrompt},
          {'role': 'user', 'content': jsonEncode(payload)},
        ],
        maxTokens: 160,
        jsonMode: true,
        timeout: const Duration(seconds: 14),
      );
      final copy = parse(content);
      if (copy == null) return null;
      return copy;
    } on AiException catch (e) {
      debugPrint('daily copy failed: $e');
      return null;
    } catch (e) {
      debugPrint('daily copy unavailable: $e');
      return null;
    }
  }

  static String _greetingFor(int hour) {
    if (hour < 11) return '早上好';
    if (hour < 14) return '中午好';
    if (hour < 18) return '下午好';
    return '晚上好';
  }

  static String _periodLabel(int hour) {
    if (hour < 11) return '早上';
    if (hour < 14) return '中午';
    if (hour < 18) return '下午';
    return '晚上';
  }

  static String _truncate(String text, int maxRunes) {
    final runes = text.runes.toList();
    if (runes.length <= maxRunes) return text;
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

  static const _unsafeWords = [
    '诊断',
    '治疗',
    '药物',
    '疾病',
    '病情',
    '医嘱',
    '保证',
    '包瘦',
    '一定瘦',
    '暴瘦',
    '羞耻',
    '太胖',
    '肥胖',
    '焦虑',
    '不吃早饭',
    '不吃早餐',
    '不吃午饭',
    '不吃午餐',
    '不吃晚饭',
    '不吃晚餐',
    '只吃一顿',
    '一天一顿',
    '代餐',
    '减肥药',
    '泻药',
    '催吐',
  ];

  static const _systemPrompt = '''
你是「轻卡」的每日鼓励文案助手，只输出一个 JSON 对象，不要 markdown，不要思考过程。
用户消息给出时段 period、当前下一餐 meal_label、记录天数、今日剩余热量和蛋白质等概况。请写一句问候和一句简短建议。
输出格式：
{"greeting":"下午好，今天也辛苦啦","tip":"晚餐蛋白质还差一点，加点鸡胸或豆腐。"}
要求：
- greeting 与 period 对应（早上用早上好、中午用中午好、下午用下午好、晚上用晚上好），不超过 14 个汉字；tip 不超过 36 个汉字。
- tip 必须结合 meal_label 指向接下来这一餐或当下时段，例如早上不要提醒吃晚餐；温暖、具体、不说教。
- remaining_calories 是全天剩余热量，不要建议在一餐里全部吃完；剩余很多时只给一个小的具体动作（如补一份蛋白质或蔬菜）。
- 如果 remaining_calories 已为负或很少，建议停止加餐或轻松活动，不要继续劝吃。
- 不建议不吃某餐、代餐、断食 24 小时或只吃一顿，不给出具体到极低热量的限制。
- 不提供医疗诊断或建议，不承诺减重效果，不制造身材焦虑。
- 不输出任何 JSON 以外的文字。''';
}
