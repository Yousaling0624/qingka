import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/models/food_units.dart';
import '../../core/providers.dart';
import '../../core/repositories/food_repository.dart';
import '../../core/repositories/meal_log_repository.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_page_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/number_input_formatter.dart';
import '../../core/widgets/unit_grams_input.dart';

part 'widgets/log_widgets.dart';

const _mealOrder = ['breakfast', 'lunch', 'dinner', 'snack'];

enum _EntryAction { edit, repeat, delete }

class LogScreen extends ConsumerWidget {
  const LogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final selectedDay = ref.watch(selectedDayProvider);
    final entries =
        ref.watch(todayEntriesProvider).value ?? const <MealEntry>[];
    final previousEntries =
        ref.watch(previousDayEntriesProvider).value ?? const <MealEntry>[];
    final previousDay = DateTime(
      selectedDay.year,
      selectedDay.month,
      selectedDay.day - 1,
    );
    final totals = ref.watch(dayTotalsProvider);
    // Budget for the selected day (that day's expenditure - planned deficit)
    // instead of the stored Targets row, which is only a stale snapshot.
    final budget = ref.watch(dailyEnergyBudgetProvider);
    final now = ref.watch(clockProvider)();
    final isToday = isSameDay(selectedDay, now);
    final targetCalories = budget?.calorieBudget;
    final remaining = budget?.remainingCalories ?? -totals.calories;
    final progress = budget == null || budget.calorieBudget <= 0
        ? 0.0
        : totals.calories / budget.calorieBudget;
    final accent = remaining >= 0 ? t.accent : t.warning;
    final quickMeal = isToday ? mealTypeForTime(now) : 'lunch';
    final encodedDay = Uri.encodeComponent(selectedDay.toIso8601String());

    return AppPageScaffold(
      title: '记录',
      subtitle: isToday
          ? '今天 · ${formatDateCn(selectedDay)}'
          : formatDateCn(selectedDay),
      actions: [
        AppIconButton(
          icon: Icons.chevron_left_rounded,
          tooltip: '前一天',
          onTap: () => _shiftDay(ref, selectedDay, -1),
        ),
        AppIconButton(
          icon: Icons.calendar_month_rounded,
          tooltip: '选择日期',
          filled: true,
          onTap: () => _pickDate(context, ref, selectedDay),
        ),
        AppIconButton(
          icon: Icons.chevron_right_rounded,
          tooltip: '后一天',
          onTap: () => _shiftDay(ref, selectedDay, 1),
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
          targetCalories: targetCalories,
          remaining: remaining,
          progress: progress,
          accent: accent,
        ),
        SizedBox(height: t.space.gap),
        _QuickLogBar(
          onCamera: () => context.push(
            '/photo?meal=$quickMeal&day=$encodedDay&source=camera',
          ),
          onDescribe: () =>
              context.push('/describe?meal=$quickMeal&day=$encodedDay'),
          onScan: () => context.push('/scan?meal=$quickMeal&day=$encodedDay'),
          onSearch: () =>
              context.push('/add-food?meal=$quickMeal&day=$encodedDay'),
        ),
        SizedBox(height: t.space.gap),
        if (previousEntries.isNotEmpty) ...[
          _CopyPreviousDayCard(
            previousDay: previousDay,
            entries: previousEntries,
            onCopy: () =>
                _copyPreviousDay(context, ref, selectedDay, previousEntries),
          ),
          SizedBox(height: t.space.gap),
        ],
        _MealGroup(
          entries: entries,
          onAdd: (mealType) => _addFood(context, selectedDay, mealType),
          onEdit: (entry) =>
              showAppSheet<void>(context, _EditEntrySheet(entry: entry)),
          onLongPress: (entry) => _showEntryActions(context, ref, entry),
          onDelete: (entry) => _deleteEntry(context, ref, entry),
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
      lastDate: ref.read(clockProvider)().add(const Duration(days: 1)),
      locale: const Locale('zh', 'CN'),
    );
    if (picked != null) {
      ref.read(selectedDayProvider.notifier).select(picked);
    }
  }

  /// Explicit day stepping from the header arrows. Date changes no longer
  /// compete with the swipe-to-delete gesture on food rows.
  void _shiftDay(WidgetRef ref, DateTime selectedDay, int delta) {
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
      case _EntryAction.repeat:
        await _repeatEntry(context, ref, entry);
      case _EntryAction.delete:
        await _deleteEntry(context, ref, entry);
    }
  }

  /// "再记一次": copies the entry's portion snapshot to today at the current
  /// time, keeping the original meal slot, with an undo action.
  Future<void> _repeatEntry(
    BuildContext context,
    WidgetRef ref,
    MealEntry entry,
  ) async {
    final repository = ref.read(mealLogRepositoryProvider);
    try {
      final id = await repository.repeatEntryToday(entry);
      if (!context.mounted) return;
      showAppSnack(
        context,
        '已记到今天 · ${entry.name}',
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => repository.deleteEntry(id),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      showAppSnack(context, '添加失败：$e', error: true);
    }
  }

  /// Copies every entry from the previous day onto [targetDay], preserving
  /// time of day and meal slot. Returns the inserted ids for undo.
  Future<void> _copyPreviousDay(
    BuildContext context,
    WidgetRef ref,
    DateTime targetDay,
    List<MealEntry> source,
  ) async {
    if (source.isEmpty) return;
    final repository = ref.read(mealLogRepositoryProvider);
    try {
      final ids = await repository.copyEntriesToDay(source, targetDay);
      if (!context.mounted) return;
      showAppSnack(
        context,
        '已复制前一天的 ${ids.length} 条记录',
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => repository.deleteEntries(ids),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      showAppSnack(context, '复制失败：$e', error: true);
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
    final repository = ref.read(mealLogRepositoryProvider);
    await repository.deleteEntry(entry.id);
    if (!context.mounted) return;
    showAppSnack(
      context,
      '已删除 ${entry.name}',
      action: SnackBarAction(
        label: '撤销',
        onPressed: () async {
          await repository.restoreEntry(entry);
        },
      ),
    );
  }
}
