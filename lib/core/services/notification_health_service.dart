import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';

import '../utils/dates.dart';

/// Display names for the health apps whose notifications the native listener
/// is allowed to keep. Keep this list in sync with
/// `NotificationHealthStore.allowedPackages` on Android.
const notificationHealthSourceLabels = <String, String>{
  'com.huawei.health': '华为运动健康',
  'com.hihonor.health': '荣耀运动健康',
  'com.mi.health': '小米运动健康',
  'com.heytap.health': 'OPPO 健康',
  'com.heytap.health.international': 'OHealth',
  'com.oneplus.health.international': 'OnePlus 健康',
  'com.sec.android.app.shealth': '三星健康',
  'com.garmin.android.apps.connectmobile': 'Garmin Connect',
  'com.huami.watch.hmwatchmanager': 'Zepp',
  'com.zepp.watch': 'Zepp',
  'com.fitbit.FitbitMobile': 'Fitbit',
  'com.gotokeep.keep': 'Keep',
};

String notificationHealthSourceLabel(String packageName) =>
    notificationHealthSourceLabels[packageName] ?? '健康通知';

/// One notification captured from an allow-listed health app. Only title,
/// text and post time are kept; other notification content is never stored.
class NotificationHealthItem {
  const NotificationHealthItem({
    required this.packageName,
    required this.title,
    required this.text,
    required this.postedAt,
  });

  final String packageName;
  final String title;
  final String text;
  final DateTime postedAt;

  String get content => '$title\n$text';
}

/// Today's values parsed from notification text.
///
/// Huawei Health and similar apps show cumulative daily numbers, so values are
/// read as-is and never summed across notifications.
class NotificationHealthSample {
  const NotificationHealthSample({
    required this.activeCalories,
    required this.steps,
    required this.sourceLabel,
    required this.sourcePackage,
    required this.updatedAt,
  });

  final double activeCalories;
  final int steps;
  final String sourceLabel;
  final String sourcePackage;
  final DateTime updatedAt;

  bool get hasData => activeCalories > 0 || steps > 0;
}

/// Raw state returned by the Android listener service.
class NotificationHealthPlatformState {
  const NotificationHealthPlatformState({
    required this.supported,
    required this.accessGranted,
    required this.items,
  });

  final bool supported;
  final bool accessGranted;
  final List<NotificationHealthItem> items;

  static const unsupported = NotificationHealthPlatformState(
    supported: false,
    accessGranted: false,
    items: [],
  );
}

/// Parsed notification state consumed by the settings page and health service.
class NotificationHealthState {
  const NotificationHealthState({
    required this.supported,
    required this.accessGranted,
    required this.items,
    this.today,
  });

  final bool supported;
  final bool accessGranted;
  final List<NotificationHealthItem> items;
  final NotificationHealthSample? today;

  bool get isReady => supported && accessGranted;

  /// Changes when the readable values change. The shell uses this to refresh
  /// health providers only when notification data actually moved.
  String get signature => [
    supported,
    accessGranted,
    today?.sourcePackage ?? '',
    today?.activeCalories.toStringAsFixed(1) ?? '',
    today?.steps ?? '',
    today?.updatedAt.millisecondsSinceEpoch ?? '',
  ].join('|');

  static const unsupported = NotificationHealthState(
    supported: false,
    accessGranted: false,
    items: [],
  );
}

/// Seam over the platform channel so parsing and state mapping are testable
/// without Android.
abstract class NotificationHealthAdapter {
  Future<NotificationHealthPlatformState> getState();

  Future<bool> openSettings();

  /// Turns native capture on or off. Disabling also drops stored text.
  Future<void> setEnabled(bool enabled);

  /// Re-captures active notifications or asks the system to reconnect the
  /// listener service.
  Future<void> refresh();

  Future<void> clear();

  Stream<NotificationHealthPlatformState> get changes;
}

class MethodChannelNotificationHealthAdapter
    implements NotificationHealthAdapter {
  static const _methodChannel = MethodChannel('qingka/notification_health');
  static const _eventChannel = EventChannel(
    'qingka/notification_health_events',
  );

  @override
  Future<NotificationHealthPlatformState> getState() async {
    try {
      final raw = await _methodChannel.invokeMethod<Object?>('getState');
      return _parseState(raw) ?? NotificationHealthPlatformState.unsupported;
    } on MissingPluginException {
      return NotificationHealthPlatformState.unsupported;
    } catch (e) {
      debugPrint('Notification health state unavailable: $e');
      return NotificationHealthPlatformState.unsupported;
    }
  }

  @override
  Future<bool> openSettings() async {
    try {
      return await _methodChannel.invokeMethod<bool>('openSettings') ?? false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      debugPrint('Notification health settings unavailable: $e');
      return false;
    }
  }

  @override
  Future<void> setEnabled(bool enabled) async {
    try {
      await _methodChannel.invokeMethod<void>('setEnabled', {
        'enabled': enabled,
      });
    } on MissingPluginException {
      // Unsupported platform; there is no native capture to toggle.
    } catch (e) {
      debugPrint('Notification health toggle failed: $e');
    }
  }

  @override
  Future<void> refresh() async {
    try {
      await _methodChannel.invokeMethod<void>('refresh');
    } on MissingPluginException {
      // Unsupported platform; there is no native capture to refresh.
    } catch (e) {
      debugPrint('Notification health refresh failed: $e');
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _methodChannel.invokeMethod<void>('clear');
    } on MissingPluginException {
      // Nothing to clear on unsupported platforms.
    } catch (e) {
      debugPrint('Notification health clear failed: $e');
    }
  }

  @override
  Stream<NotificationHealthPlatformState> get changes async* {
    try {
      await for (final event in _eventChannel.receiveBroadcastStream()) {
        final state = _parseState(event);
        if (state != null) yield state;
      }
    } on MissingPluginException {
      // Unsupported platform; the initial getState() already reported that.
    } catch (e) {
      debugPrint('Notification health events unavailable: $e');
    }
  }

  NotificationHealthPlatformState? _parseState(Object? raw) {
    if (raw is! Map) return null;
    final supported = raw['supported'] == true;
    final accessGranted = raw['accessGranted'] == true;
    final rawItems = raw['items'];
    final items = <NotificationHealthItem>[];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is! Map) continue;
        final packageName = entry['package'];
        final postedAt = entry['postedAt'];
        if (packageName is! String || postedAt is! num) continue;
        items.add(
          NotificationHealthItem(
            packageName: packageName,
            title: entry['title'] is String ? entry['title'] as String : '',
            text: entry['text'] is String ? entry['text'] as String : '',
            postedAt: DateTime.fromMillisecondsSinceEpoch(postedAt.toInt()),
          ),
        );
      }
    }
    return NotificationHealthPlatformState(
      supported: supported,
      accessGranted: accessGranted,
      items: items,
    );
  }
}

class NotificationHealthService {
  NotificationHealthService({
    NotificationHealthAdapter? adapter,
    DateTime Function()? clock,
  }) : _adapter = adapter ?? MethodChannelNotificationHealthAdapter(),
       _clock = clock ?? DateTime.now;

  final NotificationHealthAdapter _adapter;
  final DateTime Function() _clock;

  Future<NotificationHealthState> load() async {
    try {
      final platform = await _adapter.getState();
      return _stateFrom(platform);
    } catch (e) {
      debugPrint('Notification health load failed: $e');
      return NotificationHealthState.unsupported;
    }
  }

  /// Initial state followed by live updates from the listener service.
  ///
  /// [enabled] mirrors the in-app toggle to native storage so a disabled
  /// feature stops capturing and drops any text already kept. Pass null while
  /// settings are still loading to leave the native flag untouched.
  Stream<NotificationHealthState> watch({bool? enabled}) async* {
    if (enabled != null) await _adapter.setEnabled(enabled);
    yield await load();
    try {
      await for (final platform in _adapter.changes) {
        yield _stateFrom(platform);
      }
    } catch (e) {
      debugPrint('Notification health event stream failed: $e');
    }
  }

  Future<bool> openSettings() => _adapter.openSettings();

  Future<NotificationHealthState> refresh() async {
    await _adapter.refresh();
    return load();
  }

  Future<void> clear() => _adapter.clear();

  NotificationHealthState _stateFrom(NotificationHealthPlatformState platform) {
    return NotificationHealthState(
      supported: platform.supported,
      accessGranted: platform.accessGranted,
      items: platform.items,
      today: platform.supported && platform.accessGranted
          ? NotificationHealthParser.parseToday(platform.items, now: _clock())
          : null,
    );
  }
}

/// Parses cumulative daily steps / active calories out of health-app
/// notification text.
///
/// Huawei Health notification wording varies by version, so the parser accepts
/// common Chinese and English forms, prefers the newest notification for each
/// metric, and rejects workout-only, weekly and target figures.
abstract final class NotificationHealthParser {
  static final _todayPattern = RegExp(r'今日|今天|today', caseSensitive: false);
  static final _aggregatePattern = RegExp(
    r'本周|上周|近\s*7\s*天|最近\s*7\s*天|本月|上月|月度|weekly|this week|last week|monthly',
    caseSensitive: false,
  );
  static final _workoutPattern = RegExp(
    r'本次|单次|这次|刚才|运动记录|锻炼记录|配速|平均心率|恢复时间|运动时长|锻炼时长|运动\s*\d+\s*分钟|锻炼\s*\d+\s*分钟|workout\s+(?:summary|record)|this\s+(?:workout|session)|workout\s+duration',
    caseSensitive: false,
  );
  static final _sessionWorkoutPattern = RegExp(
    r'本次|单次|这次|刚才|运动记录|锻炼记录|workout\s+(?:summary|record)|this\s+(?:workout|session)',
    caseSensitive: false,
  );
  static final _dailyCalorieLabel = RegExp(
    r'活动热量|活动消耗|消耗热量|已消耗|今日(?:消耗|燃烧|活动)|active calories?|calories burned|active energy|calories\s+out',
    caseSensitive: false,
  );
  static final _dailyStepsLabel = RegExp(
    r'今日步数|步数|已走|走了|行走|步行|today[^.\n]{0,10}steps?|steps?',
    caseSensitive: false,
  );
  static final _targetPattern = RegExp(r'目标|摄入|饮食|食物|早餐|午餐|晚餐|加餐|还需|还差|剩余');
  static final _nonCalorieUnitPattern = RegExp(
    r'^\s*(?:分钟|小时|次|公里|km|米|克|g|千焦|kj|步)',
    caseSensitive: false,
  );

  static const _calorieNumber =
      r'(\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d{1,5}(?:\.\d{1,2})?)';

  static final _caloriePatterns = <RegExp>[
    RegExp(
      '(?:活动热量|活动消耗|运动消耗|消耗热量|已消耗|消耗|燃烧|active calories?|calories burned|active energy|burned)[^\\d]{0,12}'
      '$_calorieNumber\\s*(千卡|大卡|kcal|卡路里|卡)?',
      caseSensitive: false,
    ),
    RegExp(
      '(?:活动|运动)[^\\d]{0,8}$_calorieNumber\\s*(?:千卡|大卡|kcal|卡路里|卡)',
      caseSensitive: false,
    ),
    RegExp(
      '$_calorieNumber\\s*(?:千卡|大卡|kcal|卡路里)\\s*(?:活动|消耗|运动|burned)',
      caseSensitive: false,
    ),
    // Huawei Health often posts a compact "47步 / 3千卡" notification without
    // an activity keyword. Keep this fallback last so labelled values win.
    RegExp('$_calorieNumber\\s*(?:千卡|大卡|kcal|卡路里)', caseSensitive: false),
  ];

  static final _stepPatterns = <RegExp>[
    RegExp(
      r'(?:今日步数|步数|steps?)[^\d]{0,10}(\d{1,6}(?:,\d{3})*)',
      caseSensitive: false,
    ),
    RegExp(
      r'(?:已走|走了|行走|步行)[^\d]{0,10}(\d{1,6}(?:,\d{3})*)\s*步',
      caseSensitive: false,
    ),
    RegExp(r'(\d{1,6}(?:,\d{3})*)\s*步'),
    RegExp(r'(\d{1,6}(?:,\d{3})*)\s*steps?', caseSensitive: false),
  ];

  static NotificationHealthSample? parseToday(
    List<NotificationHealthItem> items, {
    DateTime? now,
    DateTime Function()? clock,
  }) {
    final current = now ?? (clock ?? DateTime.now)();
    final candidates =
        items.where((item) => isSameDay(item.postedAt, current)).toList()
          ..sort((a, b) => b.postedAt.compareTo(a.postedAt));
    if (candidates.isEmpty) return null;

    double? calories;
    int? steps;
    NotificationHealthItem? caloriesItem;
    NotificationHealthItem? stepsItem;

    for (final item in candidates) {
      final content = _usableContent(_normalize(item.content));
      if (content == null) continue;
      final parsedCalories = _parseCalories(content);
      final parsedSteps = _parseSteps(content);
      if (calories == null && parsedCalories != null) {
        calories = parsedCalories;
        caloriesItem = item;
      }
      if (steps == null && parsedSteps != null) {
        steps = parsedSteps;
        stepsItem = item;
      }
      if (calories != null && steps != null) break;
    }

    if (calories == null && steps == null) return null;
    final sourceItem = _latestContributor(caloriesItem, stepsItem);
    return NotificationHealthSample(
      activeCalories: calories ?? 0,
      steps: steps ?? 0,
      sourceLabel: notificationHealthSourceLabel(sourceItem.packageName),
      sourcePackage: sourceItem.packageName,
      updatedAt: sourceItem.postedAt,
    );
  }

  /// Drops weekly/monthly summaries. When a notification mixes a weekly total
  /// with a today figure, keep only the part after the today marker so the
  /// weekly number is never mistaken for today's value. Workout mentions are
  /// handled per clause so a daily summary may still include a workout duration.
  static String? _usableContent(String content) {
    if (!_aggregatePattern.hasMatch(content)) return content;
    final todayMatch = _todayPattern.firstMatch(content);
    if (todayMatch == null) return null;
    final before = content.substring(0, todayMatch.start);
    if (!_aggregatePattern.hasMatch(before)) return content;
    final trimmed = content.substring(todayMatch.start);
    return _aggregatePattern.hasMatch(trimmed) ? content : trimmed;
  }

  static double? _parseCalories(String content) {
    for (final pattern in _caloriePatterns) {
      for (final match in pattern.allMatches(content)) {
        final value = _number(match.group(1));
        if (value == null || value < 1 || value > 5000) continue;
        if (_targetPattern.hasMatch(match.group(0) ?? '')) continue;
        final prefix = _prefix(content, match.start, 6);
        if (_targetPattern.hasMatch(prefix)) continue;
        final unit = match.groupCount >= 2 ? match.group(2) : null;
        if (unit == null || unit.isEmpty) {
          final suffix = _suffix(content, match.end, 5);
          if (_nonCalorieUnitPattern.hasMatch(suffix)) continue;
        }
        final clause = _clauseAround(content, match.start, match.end);
        if (_isWorkoutDerived(
          content,
          clause,
          hasDailyLabel: _dailyCalorieLabel.hasMatch(clause),
        )) {
          continue;
        }
        return value;
      }
    }
    return null;
  }

  static int? _parseSteps(String content) {
    for (final pattern in _stepPatterns) {
      for (final match in pattern.allMatches(content)) {
        final value = _number(match.group(1));
        if (value == null || value < 1 || value > 100000) continue;
        if (_targetPattern.hasMatch(match.group(0) ?? '')) continue;
        final prefix = _prefix(content, match.start, 6);
        if (_targetPattern.hasMatch(prefix)) continue;
        final clause = _clauseAround(content, match.start, match.end);
        if (_isWorkoutDerived(
          content,
          clause,
          hasDailyLabel: _dailyStepsLabel.hasMatch(clause),
        )) {
          continue;
        }
        return value.round();
      }
    }
    return null;
  }

  static bool _isWorkoutDerived(
    String content,
    String clause, {
    required bool hasDailyLabel,
  }) {
    if (_workoutPattern.hasMatch(clause)) return true;
    if (!_workoutPattern.hasMatch(content)) return false;
    if (_sessionWorkoutPattern.hasMatch(content) &&
        !_todayPattern.hasMatch(clause)) {
      return true;
    }
    return !hasDailyLabel;
  }

  static String _clauseAround(String content, int start, int end) {
    var left = start;
    while (left > 0 && !_isClauseDelimiter(content.codeUnitAt(left - 1))) {
      left--;
    }
    var right = end;
    while (right < content.length &&
        !_isClauseDelimiter(content.codeUnitAt(right))) {
      right++;
    }
    return content.substring(left, right);
  }

  static bool _isClauseDelimiter(int codeUnit) =>
      codeUnit == 0x0A || // newline
      codeUnit == 0x2C || // comma
      codeUnit == 0x3002 || // 。
      codeUnit == 0x3001 || // 、
      codeUnit == 0xFF1B || // ；
      codeUnit == 0x3B || // ;
      codeUnit == 0x00B7 || // ·
      codeUnit == 0x7C || // |
      codeUnit == 0x2F; // /

  static double? _number(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.replaceAll(',', '').trim();
    return double.tryParse(cleaned);
  }

  static String _prefix(String text, int index, int length) {
    final start = index - length < 0 ? 0 : index - length;
    return text.substring(start, index);
  }

  static String _suffix(String text, int index, int length) {
    final end = index + length > text.length ? text.length : index + length;
    return text.substring(index, end);
  }

  static NotificationHealthItem _latestContributor(
    NotificationHealthItem? a,
    NotificationHealthItem? b,
  ) {
    if (a == null) return b!;
    if (b == null) return a;
    return a.postedAt.isAfter(b.postedAt) ? a : b;
  }

  /// Normalises full-width digits and punctuation so one set of patterns
  /// covers notifications written in either form.
  static String _normalize(String input) {
    final buffer = StringBuffer();
    for (final rune in input.runes) {
      if (rune >= 0xFF10 && rune <= 0xFF19) {
        buffer.writeCharCode(rune - 0xFF10 + 0x30);
      } else if (rune == 0xFF0C) {
        buffer.write(',');
      } else if (rune == 0xFF0E) {
        buffer.write('.');
      } else if (rune == 0x3000) {
        buffer.write(' ');
      } else {
        buffer.writeCharCode(rune);
      }
    }
    return buffer.toString().replaceAll(RegExp(r'[ \t]+'), ' ');
  }
}
