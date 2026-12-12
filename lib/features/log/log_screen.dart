import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/week_strip.dart';

part 'widgets/log_widgets.dart';

const _mealOrder = ['breakfast', 'lunch', 'dinner', 'snack'];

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

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: pagePaddingFor(context),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('记录', style: t.text.pageTitle),
                  SizedBox(height: t.space.xxs),
                  Text(
                    isToday ? '今天吃了什么？' : formatDateCn(selectedDay),
                    style: t.text.caption,
                  ),
                ],
              ),
            ),
            AppIconButton(
              icon: Icons.calendar_month_rounded,
              tooltip: '选择日期',
              filled: true,
              onTap: () => _pickDate(context, ref, selectedDay),
            ),
          ],
        ),
        SizedBox(height: t.space.md),
        WeekStrip(
          selectedDay: selectedDay,
          onSelect: (day) => ref.read(selectedDayProvider.notifier).select(day),
        ),
        SizedBox(height: t.space.md),
        AppCard(
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: StatColumn(
                      label: '摄入',
                      value: '${totals.calories.round()}',
                      unit: 'kcal',
                    ),
                  ),
                  _StatDivider(color: t.divider),
                  Expanded(
                    child: StatColumn(
                      label: '目标',
                      value: targets == null ? '暂无' : '${targets.calories}',
                      unit: targets == null ? null : 'kcal',
                    ),
                  ),
                  _StatDivider(color: t.divider),
                  Expanded(
                    child: StatColumn(
                      label: remaining >= 0 ? '剩余' : '超出',
                      value: targets == null
                          ? '暂无'
                          : '${remaining.abs().round()}',
                      unit: targets == null ? null : 'kcal',
                      color: targets == null
                          ? t.textSecondary
                          : remaining >= 0
                          ? t.accentStrong
                          : t.warningStrong,
                    ),
                  ),
                ],
              ),
              SizedBox(height: t.space.md),
              ProgressBar(value: progress, color: accent, height: 4),
            ],
          ),
        ),
        SizedBox(height: t.space.gap),
        for (final meal in _mealOrder) ...[
          _MealCard(
            mealType: meal,
            entries: entries.where((entry) => entry.mealType == meal).toList(),
            onAdd: () => _addFood(context, selectedDay, meal),
            onEdit: (entry) =>
                showGlassSheet<void>(context, _EditEntrySheet(entry: entry)),
            onDelete: (entry) => _deleteEntry(context, ref, entry),
          ),
          SizedBox(height: t.space.gap),
        ],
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
