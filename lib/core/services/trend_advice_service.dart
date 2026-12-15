import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import '../models/models.dart';
import '../models/trend_advice.dart';
import 'ai_service.dart';
import 'daily_copy_service.dart';

/// Produces the trends-page advice in two layers:
/// 1. a deterministic local fallback that is always available;
/// 2. an optional AI rewrite validated against the same safety rules.
///
/// The AI never sees profile identity fields, only aggregates. Suggestions
/// below [TrendSummary.safeMinCalories] or containing medical/body-shaming
/// language are rejected, and the caller keeps the fallback.
class TrendAdviceService {
  TrendAdviceService(this.ai);

  final AiService ai;

  static const _maxEncouragementRunes = 80;
  static const _maxObservationRunes = 140;
  static const _maxSuggestionRunes = 100;

  static String cacheKey(int rangeDays) =>
      '${SettingsKeys.trendAdviceCachePrefix}$rangeDays';

  static String attemptKey(int rangeDays) =>
      '${SettingsKeys.trendAdviceAttemptPrefix}$rangeDays';

  /// Always-available advice. The insufficient-data branch deliberately avoids
  /// conclusions and asks for a few more days of logging.
  TrendAdvice fallback(TrendSummary summary) {
    if (!summary.hasEnoughData) {
      return TrendAdvice(
        encouragement: _encouragement(summary),
        observation: '再记录几天，就能给你更准的建议。',
        suggestions: const ['明天尽量记录每一餐，连续 3 天后这里会出现趋势分析。'],
        insufficientData: true,
      );
    }
    return TrendAdvice(
      encouragement: _encouragement(summary),
      observation: _observation(summary),
      suggestions: _suggestions(summary),
      insufficientData: false,
    );
  }

  /// Returns null unless the AI result is valid JSON, within the copy limits
  /// and safe to show. The caller then keeps [fallback].
  TrendAdvice? parse(String content, TrendSummary summary) {
    final jsonText = _extractJsonText(content);
    if (jsonText == null) return null;
    dynamic json;
    try {
      json = jsonDecode(jsonText);
    } on FormatException {
      return null;
    }
    if (json is! Map) return null;
    return _fromMap(json, summary, fromAi: true);
  }

  Future<TrendAdvice?> generate({
    required AiConfig config,
    required TrendSummary summary,
  }) async {
    if (!config.isChatReady || !summary.hasEnoughData) return null;
    try {
      final content = await ai.chatCompletion(
        config: config,
        messages: [
          {'role': 'system', 'content': _systemPrompt},
          {'role': 'user', 'content': jsonEncode(summary.toAiPayload())},
        ],
        maxTokens: 500,
        jsonMode: true,
        timeout: const Duration(seconds: 18),
      );
      return parse(content, summary);
    } on AiException catch (e) {
      debugPrint('trend advice failed: $e');
      return null;
    } catch (e) {
      debugPrint('trend advice unavailable: $e');
      return null;
    }
  }

  static String encodeCache({
    required TrendAdvice advice,
    required String dateKey,
    required String dataKey,
  }) {
    return jsonEncode({
      'date': dateKey,
      'dataKey': dataKey,
      'encouragement': advice.encouragement,
      'observation': advice.observation,
      'suggestions': advice.suggestions,
    });
  }

  /// Reuses a cached AI result only when it is from today, for the same
  /// selected range and the same rounded data. Corrupt or unsafe cache entries
  /// are ignored so the page falls back instead of showing stale advice.
  static TrendAdvice? decodeCache({
    required String? raw,
    required String dateKey,
    required String dataKey,
    required TrendSummary summary,
  }) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      if (json['date'] != dateKey || json['dataKey'] != dataKey) return null;
      return _fromMap(json, summary, fromAi: true);
    } catch (_) {
      return null;
    }
  }

  static TrendAdvice? _fromMap(
    Map<dynamic, dynamic> json,
    TrendSummary summary, {
    required bool fromAi,
  }) {
    final rawEncouragement = json['encouragement'];
    final rawObservation = json['observation'];
    final rawSuggestions = json['suggestions'];
    if (rawEncouragement is! String ||
        rawObservation is! String ||
        rawSuggestions is! List) {
      return null;
    }

    final encouragement = rawEncouragement.trim();
    final observation = rawObservation.trim();
    final suggestions = <String>[];
    for (final item in rawSuggestions) {
      if (item is! String) return null;
      final text = item.trim();
      if (text.isEmpty) return null;
      suggestions.add(text);
    }
    if (suggestions.isEmpty || suggestions.length > 3) return null;
    if (!_validText(encouragement, 4, _maxEncouragementRunes)) return null;
    if (!_validText(observation, 8, _maxObservationRunes)) return null;
    if (suggestions.any((text) => !_validText(text, 4, _maxSuggestionRunes))) {
      return null;
    }
    if (suggestions.any(
      (text) => _unsafeCalorieTarget(text, summary.safeMinCalories),
    )) {
      return null;
    }
    // Safety boundaries must survive an uncooperative model: if the trend is
    // already risky, require at least one suggestion that addresses it,
    // otherwise keep the local fallback (which always does).
    if (summary.tooFastWeightLoss &&
        !suggestions.any((text) => _slowDownWords.any(text.contains))) {
      return null;
    }
    if (summary.avgIntake > 0 &&
        summary.avgIntake < summary.safeMinCalories &&
        !suggestions.any((text) => _eatEnoughWords.any(text.contains))) {
      return null;
    }

    return TrendAdvice(
      encouragement: encouragement,
      observation: observation,
      suggestions: List.unmodifiable(suggestions),
      insufficientData: !summary.hasEnoughData,
      fromAi: fromAi,
    );
  }

  static bool _validText(String text, int minRunes, int maxRunes) {
    if (text.contains('\n') || text.contains('\r')) return false;
    final length = text.runes.length;
    if (length < minRunes || length > maxRunes) return false;
    if (!DailyCopyService.isSafe(text)) return false;
    for (final word in _unsafeExtraWords) {
      if (text.contains(word)) return false;
    }
    return true;
  }

  /// Catches "每天只吃 1000 kcal" but allows "每天减少 500 kcal" or "把缺口
  /// 控制在 300–500 kcal", which are deficit changes rather than intake floors.
  static bool _unsafeCalorieTarget(String text, double safeMinCalories) {
    final calorie = RegExp(r'(\d{3,4})\s*(?:kcal|千卡|大卡|卡)');
    final intake = RegExp(r'(?:摄入|吃到|吃够|每天(?:只)?吃|只吃)\D{0,6}(\d{3,4})');
    final deficitWords = <String>[
      '缺口',
      '减少',
      '减掉',
      '少摄入',
      '少吃',
      '消耗',
      '运动',
      '走',
      '跑',
      '热量差',
      '降低',
    ];
    for (final clause in text.split(RegExp(r'[，。；;,\n]'))) {
      final isDeficit = deficitWords.any(clause.contains);
      if (isDeficit) continue;
      for (final pattern in [calorie, intake]) {
        for (final match in pattern.allMatches(clause)) {
          final value = int.tryParse(match.group(1)!);
          if (value != null && value < safeMinCalories) return true;
        }
      }
    }
    return false;
  }

  static String _encouragement(TrendSummary summary) {
    if (summary.loggedDays == 0) {
      return '愿意打开趋势页看看，已经是很好的开始。';
    }
    if (summary.loggedDays == 1) {
      return '已经留下 1 天记录，先把这份关注保持住。';
    }
    if (summary.loggedDays == 2) {
      return '已经记录了 2 天，节奏正在慢慢建立。';
    }
    if (summary.loggingRate >= 0.8) {
      return '近 ${summary.rangeDays} 天记录了 ${summary.loggedDays} 天，这份稳定很不容易。';
    }
    final safeDeficit =
        summary.avgDeficit > 0 &&
        summary.avgDeficit <= summary.plannedDeficit + 300 &&
        !summary.tooFastWeightLoss;
    if (safeDeficit) {
      return '近 ${summary.rangeDays} 天记录了 ${summary.loggedDays} 天，'
          '平均每天有 ${summary.avgDeficit.round()} kcal 的实际缺口，方向是稳的。';
    }
    return '近 ${summary.rangeDays} 天记录了 ${summary.loggedDays} 天，'
        '愿意面对真实数据本身就很棒。';
  }

  static String _observation(TrendSummary summary) {
    final deficitText = summary.avgDeficit >= 0
        ? '实际缺口 ${summary.avgDeficit.round()} kcal/天'
        : '摄入比消耗高 ${(-summary.avgDeficit).round()} kcal/天';
    final first =
        '平均摄入 ${summary.avgIntake.round()} kcal、'
        '消耗 ${summary.avgBurn.round()} kcal，$deficitText；'
        '记录了 ${summary.loggedDays}/${summary.rangeDays} 天。';

    final weightText = _weightText(summary);
    final macroText = summary.hasMacroData
        ? '蛋白质 ${summary.proteinPct.round()}%、'
              '脂肪 ${summary.fatPct.round()}%、'
              '碳水 ${summary.carbsPct.round()}%'
        : '';
    final second = macroText.isEmpty
        ? '$weightText。'
        : '$weightText；$macroText。';
    return '$first $second';
  }

  static String _weightText(TrendSummary summary) {
    final change = summary.weightChangeKg;
    if (change == null) return '体重记录还少，先保持每周称重';
    if (change.abs() < 0.05) return '体重基本持平';
    final direction = change < 0 ? '下降' : '上升';
    final weekly = summary.weightChangePerWeekKg ?? 0;
    final weeklyText = weekly.abs() < 0.05
        ? ''
        : '（约 ${weekly.toStringAsFixed(1)} kg/周）';
    return '体重$direction ${change.abs().toStringAsFixed(1)} kg$weeklyText';
  }

  static List<String> _suggestions(TrendSummary summary) {
    final suggestions = <String>[];
    final lowIntake =
        summary.avgIntake > 0 && summary.avgIntake < summary.safeMinCalories;

    if (lowIntake) {
      suggestions.add(
        '当前平均摄入 ${summary.avgIntake.round()} kcal，低于安全下限；'
        '先把每天吃到 ${summary.safeMinCalories.round()} kcal 以上，再谈缺口。',
      );
    }
    if (summary.tooFastWeightLoss) {
      suggestions.add(
        '体重下降约 ${summary.weightChangePctPerWeek!.abs().toStringAsFixed(1)}%/周，'
        '偏快；把计划缺口调小一些，优先保证蛋白质和睡眠。',
      );
    }
    if (!lowIntake && !summary.tooFastWeightLoss) {
      if (summary.avgDeficit < 0) {
        suggestions.add(
          '近 ${summary.rangeDays} 天平均摄入比消耗高 '
          '${(-summary.avgDeficit).round()} kcal，'
          '先把晚餐份量或含糖饮料调整一处，不用大幅节食。',
        );
      } else if (summary.plannedDeficit > 0 &&
          summary.avgDeficit + 100 < summary.plannedDeficit) {
        suggestions.add(
          '实际缺口比计划少约 '
          '${(summary.plannedDeficit - summary.avgDeficit).round()} kcal，'
          '可以每天多走 10–15 分钟，或主食减一小口。',
        );
      } else if (summary.plannedDeficit > 0 &&
          summary.avgDeficit > summary.plannedDeficit + 300) {
        suggestions.add(
          '实际缺口比计划大 '
          '${(summary.avgDeficit - summary.plannedDeficit).round()} kcal，'
          '适当加一点主食或蛋白质，避免掉得太快。',
        );
      }
    }

    if (summary.hasMacroData && summary.proteinPct < 18) {
      suggestions.add(
        '蛋白质占比约 ${summary.proteinPct.round()}%，'
        '下一餐加一份鸡胸、鱼、蛋或豆腐。',
      );
    }
    if (summary.hasMacroData && summary.fatPct > 35) {
      suggestions.add(
        '脂肪占比约 ${summary.fatPct.round()}%，'
        '少用一点油，油炸食物换到下周一次。',
      );
    }
    if (summary.hasMacroData && summary.carbsPct > 55) {
      suggestions.add(
        '碳水占比约 ${summary.carbsPct.round()}%，'
        '主食先减到一拳大小，多配一份蔬菜。',
      );
    }
    if (summary.loggedDays < summary.rangeDays) {
      suggestions.add(
        '还有 ${summary.rangeDays - summary.loggedDays} 天没有记录，'
        '先补上最容易漏的那一餐，趋势会更准。',
      );
    }
    if (summary.weightChangeKg == null) {
      suggestions.add('每周固定同一时间称重 1–2 次，体重趋势会更清楚。');
    }
    if (suggestions.isEmpty) {
      suggestions.add('保持现在的记录节奏，下一餐优先补一份蔬菜和蛋白质。');
    }
    return suggestions.take(3).toList(growable: false);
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

  static const _slowDownWords = ['放慢', '调小', '减缓', '慢一点', '减少缺口', '降低缺口'];

  static const _eatEnoughWords = ['吃够', '吃到', '不低于', '安全下限', '增加摄入'];

  static const _unsafeExtraWords = [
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
    '暴食',
    '断食 24',
  ];

  static const _systemPrompt = '''
你是「轻卡」的趋势建议助手，只输出一个 JSON 对象，不要 markdown，不要思考过程。
根据用户提供的近 N 天饮食、缺口、体重和记录完整度，写三段内容。
输出格式：
{"encouragement":"这周记录了 5 天，节奏很稳。","observation":"平均摄入 1800 kcal，实际缺口 600 kcal/天；体重下降 0.5 kg。","suggestions":["晚餐加一份鸡胸或豆腐。","每天多走 10 分钟。"]}
要求：
- encouragement 4–80 字，真诚、具体，先肯定记录习惯或一个小进步，不要空泛。
- observation 8–140 字，只根据数据描述趋势，1–2 句，不夸大。
- suggestions 1–3 条，每条 4–100 字，具体可执行；优先给一个最容易做到的动作。
- 建议要落到日常三餐，不要把全天热量集中到某一餐，也不要建议跳过某一餐、代餐或极端节食。
- 不提供医疗诊断或治疗建议，不承诺减重效果，不使用羞辱、焦虑或身材评价。
- 任何每日摄入建议不得低于 safe_min_calories。如果 avg_intake 已低于 safe_min_calories，先建议吃够，不要建议继续减少。
- 如果 too_fast 为 true，建议放慢速度，把缺口调小。
- 如果 logged_days 少于 3，只鼓励继续记录，不下结论。
- 不输出任何 JSON 以外的文字。''';
}
