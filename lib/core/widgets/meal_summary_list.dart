import 'package:flutter/material.dart';

import '../db/app_database.dart';
import '../theme/app_tokens.dart';
import '../utils/dates.dart';
import 'app_card.dart';

const _mealOrder = ['breakfast', 'lunch', 'dinner', 'snack'];

/// Today's meals at a glance. No "+" buttons: the record screen owns adding,
/// while this list only navigates.
class MealSummaryList extends StatelessWidget {
  const MealSummaryList({
    super.key,
    required this.entries,
    required this.onOpenAll,
    this.onMealTap,
  });

  final List<MealEntry> entries;
  final VoidCallback onOpenAll;
  final ValueChanged<String>? onMealTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AppCard(
      padding: EdgeInsets.fromLTRB(
        t.space.card,
        t.space.sm,
        t.space.card,
        t.space.xs,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Text('今日记录', style: t.text.cardTitle),
              const Spacer(),
              TextButton(
                onPressed: onOpenAll,
                child: Text(entries.isEmpty ? '去记录' : '全部'),
              ),
            ],
          ),
          for (var i = 0; i < _mealOrder.length; i++) ...[
            if (i > 0) Divider(height: 1, color: t.divider),
            _MealRow(
              mealType: _mealOrder[i],
              entries: entries
                  .where((entry) => entry.mealType == _mealOrder[i])
                  .toList(),
              onTap: onMealTap == null ? null : () => onMealTap!(_mealOrder[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _MealRow extends StatelessWidget {
  const _MealRow({required this.mealType, required this.entries, this.onTap});

  final String mealType;
  final List<MealEntry> entries;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final total = entries.fold<double>(0, (sum, entry) => sum + entry.calories);
    final summary = _summary(entries);
    final row = Padding(
      padding: EdgeInsets.symmetric(vertical: t.space.sm + 1),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: t.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(_mealIcon(mealType), size: 18, color: t.accentStrong),
          ),
          SizedBox(width: t.space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(mealTypeLabel(mealType), style: t.text.bodyStrong),
                const SizedBox(height: 2),
                Text(
                  summary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.caption,
                ),
              ],
            ),
          ),
          SizedBox(width: t.space.sm),
          if (entries.isNotEmpty)
            Text(
              '${formatNutrient(total)} kcal',
              style: t.text.numberSmall.copyWith(color: t.textSecondary),
            ),
          if (onTap != null) ...[
            SizedBox(width: t.space.xxs),
            Icon(Icons.chevron_right_rounded, size: 18, color: t.textTertiary),
          ],
        ],
      ),
    );

    if (onTap == null) return row;
    return PressableScale(onTap: onTap, child: row);
  }

  String _summary(List<MealEntry> entries) {
    if (entries.isEmpty) return '还没记录';
    final names = entries.map((entry) => entry.name).toList();
    if (names.length <= 2) return names.join(' · ');
    return '${names.take(2).join(' · ')} 等 ${names.length} 项';
  }

  IconData _mealIcon(String mealType) => switch (mealType) {
    'breakfast' => Icons.free_breakfast_rounded,
    'lunch' => Icons.lunch_dining_rounded,
    'dinner' => Icons.dinner_dining_rounded,
    _ => Icons.cookie_rounded,
  };
}
