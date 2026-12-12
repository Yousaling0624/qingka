import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_page_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

part 'widgets/log_widgets.dart';

const _mealOrder = ['breakfast', 'lunch', 'dinner', 'snack'];

enum _EntryAction { edit, delete }

class LogScreen extends ConsumerWidget {
  const LogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final selectedDay = ref.watch(selectedDayProvider);
    final entries =
        ref.watch(todayEntriesProvider).value ?? const <MealEntry>[];
    final totals = ref.watch(dayTotalsProvider);
    final targets = ref.watch(macroTargetsProvider);
    final isToday = isSameDay(selectedDay, DateTime.now());
    final remaining = (targets?.calories ?? 0) - totals.calories;
    final progress = targets == null || targets.calories <= 0
        ? 0.0
        : totals.calories / targets.calories;
    final accent = remaining >= 0 ? t.accent : t.warning;

    return AppPageScaffold(
      title: '记录',
      subtitle: isToday
          ? '今天 · ${formatDateCn(selectedDay)}'
          : formatDateCn(selectedDay),
      actions: [
        AppIconButton(
          icon: Icons.calendar_month_rounded,
          tooltip: '选择日期',
          filled: true,
          onTap: () => _pickDate(context, ref, selectedDay),
        ),
      ],
      children: [
        _WeekPager(
          selectedDay: selectedDay,
          onSelect: (day) => ref.read(selectedDayProvider.notifier).select(day),
        ),
        SizedBox(height: t.space.md),
        _SummaryCard(
          intake: totals.calories,
          targetCalories: targets?.calories,
          remaining: remaining,
          progress: progress,
          accent: accent,
        ),
        SizedBox(height: t.space.gap),
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: (details) =>
              _shiftSelectedDay(ref, selectedDay, details),
          child: Column(
            children: [
              for (var i = 0; i < _mealOrder.length; i++) ...[
                if (i > 0) SizedBox(height: t.space.gap),
                _MealCard(
                  mealType: _mealOrder[i],
                  entries: entries
                      .where((entry) => entry.mealType == _mealOrder[i])
                      .toList(),
                  onAdd: () => _addFood(context, selectedDay, _mealOrder[i]),
                  onEdit: (entry) => showAppSheet<void>(
                    context,
                    _EditEntrySheet(entry: entry),
                  ),
                  onLongPress: (entry) =>
                      _showEntryActions(context, ref, entry),
                  onDelete: (entry) => _deleteEntry(context, ref, entry),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickDate(
    BuildContext context,
    WidgetRef ref,
    DateTime selectedDay,
  ) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: selectedDay,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      locale: const Locale('zh', 'CN'),
    );
    if (picked != null) {
      ref.read(selectedDayProvider.notifier).select(picked);
    }
  }

  /// Horizontal flicks over the meal list step one day back/forward. Vertical
  /// drags are left to the page scroll view, and horizontal drags that start on
  /// a food row are claimed by its [Dismissible].
  void _shiftSelectedDay(
    WidgetRef ref,
    DateTime selectedDay,
    DragEndDetails details,
  ) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 240) return;
    final delta = velocity > 0 ? -1 : 1;
    ref
        .read(selectedDayProvider.notifier)
        .select(selectedDay.add(Duration(days: delta)));
  }

  Future<void> _showEntryActions(
    BuildContext context,
    WidgetRef ref,
    MealEntry entry,
  ) async {
    final action = await showAppSheet<_EntryAction>(
      context,
      _EntryActionsSheet(entry: entry),
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case _EntryAction.edit:
        await showAppSheet<void>(context, _EditEntrySheet(entry: entry));
      case _EntryAction.delete:
        await _deleteEntry(context, ref, entry);
    }
  }

  void _addFood(BuildContext context, DateTime day, String mealType) {
    final encodedDay = Uri.encodeComponent(day.toIso8601String());
    context.push('/add-food?meal=$mealType&day=$encodedDay');
  }

  Future<void> _deleteEntry(
    BuildContext context,
    WidgetRef ref,
    MealEntry entry,
  ) async {
    final db = ref.read(databaseProvider);
    await db.deleteMealEntry(entry.id);
    if (!context.mounted) return;
    showAppSnack(
      context,
      '已删除 ${entry.name}',
      action: SnackBarAction(
        label: '撤销',
        onPressed: () async {
          await db
              .into(db.mealEntries)
              .insertOnConflictUpdate(entry.toCompanion(false));
        },
      ),
    );
  }
}
