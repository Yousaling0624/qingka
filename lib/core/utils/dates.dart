import 'package:intl/intl.dart';

DateTime startOfDay(DateTime date) => DateTime(date.year, date.month, date.day);

DateTime endOfDay(DateTime date) =>
    startOfDay(date).add(const Duration(days: 1));

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String dateKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

const _weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

String formatDateCn(DateTime date) =>
    '${date.month}月${date.day}日 ${_weekdays[date.weekday - 1]}';

String formatShortDate(DateTime date) => '${date.month}/${date.day}';

String formatTime(DateTime date) => DateFormat('HH:mm').format(date);

String formatDateTime(DateTime date) =>
    '${date.month}月${date.day}日 ${formatTime(date)}';

String mealTypeLabel(String type) => switch (type) {
  'breakfast' => '早餐',
  'lunch' => '午餐',
  'dinner' => '晚餐',
  'snack' => '加餐',
  _ => '记录',
};

String mealTypeForTime(DateTime time) {
  final hour = time.hour;
  if (hour >= 5 && hour < 10) return 'breakfast';
  if (hour >= 10 && hour < 15) return 'lunch';
  if (hour >= 15 && hour < 21) return 'dinner';
  return 'snack';
}

String formatKcal(num value) => '${value.round()} kcal';

String formatGrams(num value) {
  final rounded = value.roundToDouble();
  if ((value - rounded).abs() < 0.05) return '${rounded.toInt()} g';
  return '${value.toStringAsFixed(1)} g';
}

String formatSigned(num value) {
  final rounded = value.round();
  return rounded > 0 ? '+$rounded' : '$rounded';
}
