import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/common.dart';

const _mealOrder = ['breakfast', 'lunch', 'dinner', 'snack'];

class LogScreen extends ConsumerWidget {
  const LogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedDay = ref.watch(selectedDayProvider);
    final entries =
        ref.watch(todayEntriesProvider).value ?? const <MealEntry>[];
    final totals = ref.watch(dayTotalsProvider);
    final targets = ref.watch(macroTargetsProvider);
    final isToday = isSameDay(selectedDay, DateTime.now());
    final mealNow = mealTypeForTime(DateTime.now());
    final remaining = (targets?.calories ?? 0) - totals.calories;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: pagePadding,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '记录',
                    style: TextStyle(
                      fontSize: AppFontSizes.s28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.8,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s3),
                  Text(
                    isToday ? '今天吃了什么？' : formatDateCn(selectedDay),
                    style: const TextStyle(
                      fontSize: AppFontSizes.s12,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            GlassIconButton(
              icon: Icons.calendar_month_rounded,
              tooltip: '选择日期',
              onTap: () => _pickDate(context, ref, selectedDay),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.s14),
        _DateStrip(
          selectedDay: selectedDay,
          onSelect: (day) => ref.read(selectedDayProvider.notifier).select(day),
        ),
        const SizedBox(height: AppSpacing.s14),
        GlassCard(
          radius: AppRadii.r26,
          padding: const EdgeInsets.all(AppSpacing.s18),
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
                  _divider(),
                  Expanded(
                    child: StatColumn(
                      label: '目标',
                      value: targets == null ? '--' : '${targets.calories}',
                      unit: 'kcal',
                    ),
                  ),
                  _divider(),
                  Expanded(
                    child: StatColumn(
                      label: remaining >= 0 ? '剩余' : '超出',
                      value: targets == null
                          ? '--'
                          : '${remaining.abs().round()}',
                      unit: 'kcal',
                      color: remaining >= 0 ? AppColors.mint : AppColors.orange,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.s13),
              ProgressBar(
                value: targets == null || targets.calories <= 0
                    ? 0
                    : totals.calories / targets.calories,
                color: remaining >= 0 ? AppColors.mint : AppColors.orange,
                height: 7,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.s14),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => context.push(
                  '/photo?meal=$mealNow&day=${Uri.encodeComponent(selectedDay.toIso8601String())}',
                ),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
                icon: const Icon(Icons.camera_alt_rounded, size: 18),
                label: const Text('拍照记录'),
              ),
            ),
            const SizedBox(width: AppSpacing.s10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _addFood(context, selectedDay, mealNow),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
                icon: const Icon(Icons.edit_rounded, size: 17),
                label: const Text('手动添加'),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.s18),
        for (final meal in _mealOrder) ...[
          _MealSection(
            mealType: meal,
            entries: entries.where((e) => e.mealType == meal).toList(),
            onAdd: () => _addFood(context, selectedDay, meal),
            onEdit: (entry) => _editEntry(context, entry),
            onDelete: (entry) => _deleteEntry(context, ref, entry),
          ),
          const SizedBox(height: AppSpacing.s12),
        ],
      ],
    );
  }

  Widget _divider() => Container(
    width: 1,
    height: 28,
    color: Colors.white.withValues(alpha: 0.10),
  );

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

  void _editEntry(BuildContext context, MealEntry entry) {
    showGlassSheet<void>(context, _EditEntrySheet(entry: entry));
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

class _DateStrip extends StatelessWidget {
  const _DateStrip({required this.selectedDay, required this.onSelect});

  final DateTime selectedDay;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final today = startOfDay(DateTime.now());
    return SizedBox(
      height: 66,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: 7,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.s8),
        itemBuilder: (context, index) {
          final date = selectedDay.add(Duration(days: index - 3));
          final selected = isSameDay(date, selectedDay);
          final isToday = isSameDay(date, today);
          return GestureDetector(
            onTap: () => onSelect(date),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 52,
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.s7),
              decoration: BoxDecoration(
                color: selected
                    ? AppColors.mint.withValues(alpha: 0.14)
                    : Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(AppRadii.r16),
                border: Border.all(
                  color: selected
                      ? AppColors.mint.withValues(alpha: 0.45)
                      : Colors.white.withValues(alpha: 0.08),
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _weekday(date),
                    style: TextStyle(
                      fontSize: AppFontSizes.s10,
                      color: selected ? AppColors.mint : AppColors.muted,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s3),
                  Text(
                    '${date.day}',
                    style: TextStyle(
                      fontSize: AppFontSizes.s17,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppColors.mint : AppColors.text,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s2),
                  Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isToday
                          ? (selected ? AppColors.mint : AppColors.orange)
                          : Colors.transparent,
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

class _MealSection extends StatelessWidget {
  const _MealSection({
    required this.mealType,
    required this.entries,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
  });

  final String mealType;
  final List<MealEntry> entries;
  final VoidCallback onAdd;
  final ValueChanged<MealEntry> onEdit;
  final ValueChanged<MealEntry> onDelete;

  @override
  Widget build(BuildContext context) {
    final total = entries.fold<double>(0, (sum, e) => sum + e.calories);
    return GlassCard(
      radius: AppRadii.r24,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s14,
        AppSpacing.s12,
        AppSpacing.s14,
        AppSpacing.s12,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.mint.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(AppRadii.r11),
                ),
                child: Icon(
                  _mealIcon(mealType),
                  size: 18,
                  color: AppColors.mint,
                ),
              ),
              const SizedBox(width: AppSpacing.s10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      mealTypeLabel(mealType),
                      style: const TextStyle(
                        fontSize: AppFontSizes.s14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      entries.isEmpty
                          ? '还没有记录'
                          : '${entries.length} 项 · ${total.round()} kcal',
                      style: const TextStyle(
                        fontSize: AppFontSizes.s10_5,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onAdd,
                tooltip: '添加${mealTypeLabel(mealType)}',
                icon: const Icon(Icons.add_rounded, size: 21),
                color: AppColors.mint,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          if (entries.isEmpty)
            const Padding(
              padding: EdgeInsets.only(
                top: AppSpacing.s4,
                bottom: AppSpacing.s2,
              ),
              child: Row(
                children: [
                  SizedBox(width: 44),
                  Icon(
                    Icons.add_circle_outline_rounded,
                    size: 15,
                    color: AppColors.muted,
                  ),
                  SizedBox(width: AppSpacing.s6),
                  Text(
                    '点右上角 + 记录这一餐',
                    style: TextStyle(
                      fontSize: AppFontSizes.s11,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            )
          else
            for (final entry in entries)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.s8),
                child: Dismissible(
                  key: ValueKey(entry.id),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: AppSpacing.s16),
                    decoration: BoxDecoration(
                      color: AppColors.red.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(AppRadii.r14),
                    ),
                    child: const Icon(
                      Icons.delete_outline_rounded,
                      color: AppColors.red,
                      size: 20,
                    ),
                  ),
                  onDismissed: (_) => onDelete(entry),
                  child: GestureDetector(
                    onTap: () => onEdit(entry),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.s11,
                        vertical: AppSpacing.s10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.035),
                        borderRadius: BorderRadius.circular(AppRadii.r14),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: AppFontSizes.s13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.s2),
                                Text(
                                  '${formatGrams(entry.grams)} · '
                                  '蛋白 ${entry.proteinG.round()}g · '
                                  '脂肪 ${entry.fatG.round()}g · '
                                  '碳水 ${entry.carbsG.round()}g',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: AppFontSizes.s10,
                                    color: AppColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: AppSpacing.s8),
                          Text(
                            '${entry.calories.round()} kcal',
                            style: const TextStyle(
                              fontSize: AppFontSizes.s12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  IconData _mealIcon(String mealType) => switch (mealType) {
    'breakfast' => Icons.free_breakfast_rounded,
    'lunch' => Icons.lunch_dining_rounded,
    'dinner' => Icons.dinner_dining_rounded,
    _ => Icons.cookie_rounded,
  };
}

class _EditEntrySheet extends ConsumerStatefulWidget {
  const _EditEntrySheet({required this.entry});

  final MealEntry entry;

  @override
  ConsumerState<_EditEntrySheet> createState() => _EditEntrySheetState();
}

class _EditEntrySheetState extends ConsumerState<_EditEntrySheet> {
  late final TextEditingController _grams;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _grams = TextEditingController(text: widget.entry.grams.round().toString());
  }

  @override
  void dispose() {
    _grams.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final grams = double.tryParse(_grams.text.trim()) ?? entry.grams;
    final ratio = entry.grams <= 0 ? 1.0 : grams / entry.grams;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '修改份量',
          style: TextStyle(
            fontSize: AppFontSizes.s20,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: AppSpacing.s4),
        Text(
          '${mealTypeLabel(entry.mealType)} · ${formatTime(entry.eatenAt)}',
          style: const TextStyle(
            fontSize: AppFontSizes.s11_5,
            color: AppColors.muted,
          ),
        ),
        const SizedBox(height: AppSpacing.s18),
        Text(
          entry.name,
          style: const TextStyle(
            fontSize: AppFontSizes.s16,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: AppSpacing.s12),
        TextField(
          controller: _grams,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: '份量', suffixText: 'g'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: AppSpacing.s16),
        Container(
          padding: const EdgeInsets.all(AppSpacing.s14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(AppRadii.r16),
          ),
          child: Row(
            children: [
              Expanded(
                child: StatColumn(
                  label: '热量',
                  value: '${(entry.calories * ratio).round()}',
                  unit: 'kcal',
                  color: AppColors.mint,
                ),
              ),
              Expanded(
                child: StatColumn(
                  label: '蛋白',
                  value: '${(entry.proteinG * ratio).round()}',
                  unit: 'g',
                ),
              ),
              Expanded(
                child: StatColumn(
                  label: '脂肪',
                  value: '${(entry.fatG * ratio).round()}',
                  unit: 'g',
                ),
              ),
              Expanded(
                child: StatColumn(
                  label: '碳水',
                  value: '${(entry.carbsG * ratio).round()}',
                  unit: 'g',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.s18),
        Row(
          children: [
            TextButton.icon(
              onPressed: _saving
                  ? null
                  : () async {
                      final ok = await confirmAction(
                        context,
                        title: '删除这条记录？',
                        message: '删除后无法恢复。',
                        confirmLabel: '删除',
                        destructive: true,
                      );
                      if (!ok) return;
                      if (!context.mounted) return;
                      await ref
                          .read(databaseProvider)
                          .deleteMealEntry(entry.id);
                      if (!context.mounted) return;
                      Navigator.of(context).pop();
                    },
              style: TextButton.styleFrom(foregroundColor: AppColors.red),
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('删除'),
            ),
            const Spacer(),
            FilledButton(
              onPressed: _saving
                  ? null
                  : () async {
                      final newGrams = double.tryParse(_grams.text.trim());
                      if (newGrams == null ||
                          newGrams <= 0 ||
                          newGrams > 3000) {
                        showAppSnack(context, '请输入 1–3000g 的份量', error: true);
                        return;
                      }
                      setState(() => _saving = true);
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        final patchRatio = entry.grams <= 0
                            ? 1.0
                            : newGrams / entry.grams;
                        await ref
                            .read(databaseProvider)
                            .updateMealEntry(
                              entry.id,
                              MealEntriesCompanion(
                                grams: Value(newGrams),
                                calories: Value(entry.calories * patchRatio),
                                proteinG: Value(entry.proteinG * patchRatio),
                                fatG: Value(entry.fatG * patchRatio),
                                carbsG: Value(entry.carbsG * patchRatio),
                                sodiumMg: Value(entry.sodiumMg * patchRatio),
                              ),
                            );
                        if (!context.mounted) return;
                        Navigator.of(context).pop();
                        messenger.showSnackBar(
                          const SnackBar(content: Text('份量已更新')),
                        );
                      } catch (e) {
                        if (!mounted) return;
                        setState(() => _saving = false);
                        if (!context.mounted) return;
                        showAppSnack(context, '更新失败：$e', error: true);
                      }
                    },
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('保存'),
            ),
          ],
        ),
      ],
    );
  }
}
