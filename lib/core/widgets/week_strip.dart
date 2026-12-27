import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import '../theme/app_tokens.dart';
import '../utils/dates.dart';
import 'app_card.dart';

/// Seven-day strip used on the record page. The selected day is a solid
/// accentStrong circle; today keeps a small dot underneath.
class WeekStrip extends ConsumerWidget {
  const WeekStrip({
    super.key,
    required this.selectedDay,
    required this.onSelect,
  });

  final DateTime selectedDay;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final today = startOfDay(ref.watch(clockProvider)());
    return SizedBox(
      height: 72,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: 7,
        separatorBuilder: (_, _) => SizedBox(width: t.space.sm),
        itemBuilder: (context, index) {
          final date = selectedDay.add(Duration(days: index - 3));
          final selected = isSameDay(date, selectedDay);
          final isToday = isSameDay(date, today);
          return PressableScale(
            onTap: () => onSelect(date),
            child: SizedBox(
              width: 48,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _weekday(date),
                    style: t.text.caption.copyWith(
                      color: selected ? t.accentStrong : t.textSecondary,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                  SizedBox(height: t.space.xxs + 1),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOut,
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected ? t.accentStrong : Colors.transparent,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${date.day}',
                      style: t.text.number.copyWith(
                        color: selected
                            ? t.onAccent
                            : isToday
                            ? t.accentStrong
                            : t.textPrimary,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  SizedBox(height: t.space.xxs),
                  Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isToday ? t.accentStrong : Colors.transparent,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  String _weekday(DateTime date) =>
      const ['一', '二', '三', '四', '五', '六', '日'][date.weekday - 1];
}
