part of '../log_screen.dart';

/// Horizontal week pager. Each page is one Monday-first calendar week; tapping
/// a day selects it, while swiping only moves the visible week.
class _WeekPager extends StatefulWidget {
  const _WeekPager({required this.selectedDay, required this.onSelect});

  final DateTime selectedDay;
  final ValueChanged<DateTime> onSelect;

  @override
  State<_WeekPager> createState() => _WeekPagerState();
}

class _WeekPagerState extends State<_WeekPager> {
  /// Monday before the earliest selectable day (2020-01-01).
  static final DateTime _anchor = DateTime(2019, 12, 30);
  static const int _weekCount = 1040;

  late final PageController _controller;

  @override
  void initState() {
    super.initState();
    _controller = PageController(initialPage: _pageFor(widget.selectedDay));
  }

  @override
  void didUpdateWidget(covariant _WeekPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (isSameDay(oldWidget.selectedDay, widget.selectedDay)) return;
    final page = _pageFor(widget.selectedDay);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      if (_controller.page?.round() == page) return;
      _controller.animateToPage(
        page,
        duration: AppMotion.page,
        curve: AppMotion.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int _pageFor(DateTime day) {
    final base = startOfDay(day);
    final monday = base.subtract(Duration(days: base.weekday - 1));
    final index = monday.difference(_anchor).inDays ~/ 7;
    if (index < 0) return 0;
    if (index >= _weekCount) return _weekCount - 1;
    return index;
  }

  @override
  Widget build(BuildContext context) {
    final today = startOfDay(DateTime.now());
    return SizedBox(
      height: 78,
      child: PageView.builder(
        controller: _controller,
        itemCount: _weekCount,
        itemBuilder: (context, index) {
          final monday = _anchor.add(Duration(days: index * 7));
          return Row(
            children: [
              for (var offset = 0; offset < 7; offset++)
                _DayCell(
                  date: monday.add(Duration(days: offset)),
                  selectedDay: widget.selectedDay,
                  today: today,
                  onSelect: widget.onSelect,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.selectedDay,
    required this.today,
    required this.onSelect,
  });

  final DateTime date;
  final DateTime selectedDay;
  final DateTime today;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final selected = isSameDay(date, selectedDay);
    final isToday = isSameDay(date, today);
    final numberColor = selected
        ? t.onAccent
        : isToday
        ? t.accentStrong
        : t.textSecondary;
    final duration = AppMotion.duration(context, AppMotion.nav);

    return Expanded(
      child: PressableScale(
        onTap: () => onSelect(date),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedDefaultTextStyle(
              duration: duration,
              curve: AppMotion.easeOut,
              style: t.text.caption.copyWith(
                color: selected ? t.accentStrong : t.textSecondary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
              child: Text(_weekday(date)),
            ),
            SizedBox(height: t.space.xxs),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: AnimatedContainer(
                duration: duration,
                curve: AppMotion.easeOut,
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? t.accentStrong : Colors.transparent,
                  shape: BoxShape.circle,
                ),
                child: AnimatedDefaultTextStyle(
                  duration: duration,
                  curve: AppMotion.easeOut,
                  style: t.text.number.copyWith(
                    color: numberColor,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                  child: Text('${date.day}'),
                ),
              ),
            ),
            SizedBox(height: t.space.xxs),
            AnimatedContainer(
              duration: duration,
              curve: AppMotion.easeOut,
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
  }

  String _weekday(DateTime date) =>
      const ['一', '二', '三', '四', '五', '六', '日'][date.weekday - 1];
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.intake,
    required this.targetCalories,
    required this.remaining,
    required this.progress,
    required this.accent,
  });

  final double intake;
  final int? targetCalories;
  final double remaining;
  final double progress;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasTarget = targetCalories != null;
    final over = remaining < 0;

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: StatBlock(
                  label: '摄入',
                  value: '${intake.round()}',
                  unit: 'kcal',
                  align: CrossAxisAlignment.center,
                  valueStyle: t.text.number,
                ),
              ),
              _StatDivider(color: t.divider),
              Expanded(
                child: StatBlock(
                  label: '目标',
                  value: hasTarget ? '$targetCalories' : '暂无',
                  unit: hasTarget ? 'kcal' : null,
                  align: CrossAxisAlignment.center,
                  valueStyle: t.text.number,
                ),
              ),
              _StatDivider(color: t.divider),
              Expanded(
                child: StatBlock(
                  label: over ? '超出' : '剩余',
                  value: hasTarget ? '${remaining.abs().round()}' : '暂无',
                  unit: hasTarget ? 'kcal' : null,
                  color: !hasTarget
                      ? t.textSecondary
                      : over
                      ? t.warningStrong
                      : t.accentStrong,
                  align: CrossAxisAlignment.center,
                  valueStyle: t.text.number,
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.lg),
          ProgressBar(value: progress, color: accent, height: t.space.sm),
        ],
      ),
    );
  }
}

class _StatDivider extends StatelessWidget {
  const _StatDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(width: 1, height: 32, color: color);
  }
}

class _MealGroup extends StatelessWidget {
  const _MealGroup({
    required this.entries,
    required this.onAdd,
    required this.onEdit,
    required this.onLongPress,
    required this.onDelete,
  });

  final List<MealEntry> entries;
  final ValueChanged<String> onAdd;
  final ValueChanged<MealEntry> onEdit;
  final ValueChanged<MealEntry> onLongPress;
  final ValueChanged<MealEntry> onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ClipRRect(
      borderRadius: BorderRadius.circular(t.radii.card),
      child: BentoCard(
        padding: EdgeInsets.zero,
        child: AnimatedSize(
          duration: AppMotion.duration(context, AppMotion.page),
          curve: AppMotion.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(
            children: [
              for (var i = 0; i < _mealOrder.length; i++) ...[
                if (i > 0)
                  Container(height: t.space.hairline, color: t.divider),
                _MealSection(
                  mealType: _mealOrder[i],
                  entries: entries
                      .where((entry) => entry.mealType == _mealOrder[i])
                      .toList(),
                  onAdd: () => onAdd(_mealOrder[i]),
                  onEdit: onEdit,
                  onLongPress: onLongPress,
                  onDelete: onDelete,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MealSection extends StatelessWidget {
  const _MealSection({
    required this.mealType,
    required this.entries,
    required this.onAdd,
    required this.onEdit,
    required this.onLongPress,
    required this.onDelete,
  });

  final String mealType;
  final List<MealEntry> entries;
  final VoidCallback onAdd;
  final ValueChanged<MealEntry> onEdit;
  final ValueChanged<MealEntry> onLongPress;
  final ValueChanged<MealEntry> onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final total = entries.fold<double>(0, (sum, entry) => sum + entry.calories);
    final addButton = AppIconButton(
      icon: Icons.add_rounded,
      tooltip: '添加${mealTypeLabel(mealType)}',
      filled: true,
      size: AppSpacing.s32,
      iconSize: AppSpacing.s18,
      onTap: onAdd,
    );

    if (entries.isEmpty) {
      return SizedBox(
        height: AppMetrics.compactRowHeight,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: t.space.lg),
          child: Row(
            children: [
              Text(mealTypeLabel(mealType), style: t.text.bodyStrong),
              SizedBox(width: t.space.sm),
              Expanded(child: Text('还没记录', style: t.text.caption)),
              addButton,
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: AppMetrics.compactRowHeight,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: t.space.lg),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    mealTypeLabel(mealType),
                    style: t.text.bodyStrong,
                  ),
                ),
                Text(
                  '${total.round()} kcal',
                  style: t.text.numberSmall.copyWith(color: t.textSecondary),
                ),
                SizedBox(width: t.space.sm),
                addButton,
              ],
            ),
          ),
        ),
        for (final entry in entries)
          _EntryRow(
            entry: entry,
            onEdit: () => onEdit(entry),
            onLongPress: () => onLongPress(entry),
            onDelete: () => onDelete(entry),
          ),
      ],
    );
  }
}

IconData _mealIcon(String mealType) => switch (mealType) {
  'breakfast' => Icons.free_breakfast_rounded,
  'lunch' => Icons.lunch_dining_rounded,
  'dinner' => Icons.dinner_dining_rounded,
  _ => Icons.cookie_rounded,
};

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.entry,
    required this.onEdit,
    required this.onLongPress,
    required this.onDelete,
  });

  final MealEntry entry;
  final VoidCallback onEdit;
  final VoidCallback onLongPress;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Dismissible(
      key: ValueKey(entry.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: EdgeInsets.only(right: t.space.lg),
        color: t.warningSoft,
        child: Icon(
          Icons.delete_outline_rounded,
          color: t.warningStrong,
          size: 20,
        ),
      ),
      onDismissed: (_) => onDelete(),
      child: PressableScale(
        onTap: onEdit,
        onLongPress: onLongPress,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: AppMetrics.compactRowHeight,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: t.space.lg,
            vertical: t.space.sm,
          ),
          child: Row(
            children: [
              _EntryThumbnail(entry: entry),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.text.bodyStrong,
                    ),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      formatGrams(entry.grams),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.text.caption,
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              Text(
                '${entry.calories.round()} kcal',
                style: t.text.numberSmall.copyWith(color: t.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EntryThumbnail extends StatelessWidget {
  const _EntryThumbnail({required this.entry});

  final MealEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final fallback = FeatureIcon(
      icon: _mealIcon(entry.mealType),
      color: t.accentStrong,
      size: AppSpacing.s40,
      iconSize: AppSpacing.s20,
    );
    final path = entry.photoPath;
    if (path == null || path.isEmpty) return fallback;
    final file = File(path);
    if (!file.existsSync()) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(t.radii.iconTile),
      child: Image.file(
        file,
        width: AppSpacing.s40,
        height: AppSpacing.s40,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => fallback,
      ),
    );
  }
}

class _EntryActionsSheet extends StatelessWidget {
  const _EntryActionsSheet({required this.entry});

  final MealEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          entry.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.text.section,
        ),
        SizedBox(height: t.space.xxs),
        Text(
          '${mealTypeLabel(entry.mealType)} · ${formatTime(entry.eatenAt)} · '
          '${entry.calories.round()} kcal',
          style: t.text.caption,
        ),
        SizedBox(height: t.space.lg),
        NestedTile(
          title: '编辑',
          subtitle: '修改份量与营养',
          leading: Icon(Icons.edit_outlined, size: 20, color: t.textSecondary),
          onTap: () => Navigator.of(context).pop(_EntryAction.edit),
        ),
        SizedBox(height: t.space.sm),
        NestedTile(
          title: '删除',
          subtitle: '从这一天移除这条记录',
          leading: Icon(
            Icons.delete_outline_rounded,
            size: 20,
            color: t.warningStrong,
          ),
          onTap: () => Navigator.of(context).pop(_EntryAction.delete),
        ),
      ],
    );
  }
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
    final t = context.tokens;
    final entry = widget.entry;
    final grams = double.tryParse(_grams.text.trim()) ?? entry.grams;
    final ratio = entry.grams <= 0 ? 1.0 : grams / entry.grams;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('修改份量', style: t.text.section),
        SizedBox(height: t.space.xxs),
        Text(
          '${mealTypeLabel(entry.mealType)} · ${formatTime(entry.eatenAt)}',
          style: t.text.caption,
        ),
        SizedBox(height: t.space.lg),
        Text(entry.name, style: t.text.bodyStrong),
        SizedBox(height: t.space.md),
        TextField(
          controller: _grams,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: '份量', suffixText: 'g'),
          onChanged: (_) => setState(() {}),
        ),
        SizedBox(height: t.space.md),
        Container(
          padding: EdgeInsets.all(t.space.md),
          decoration: BoxDecoration(
            color: t.cardMuted,
            borderRadius: BorderRadius.circular(t.radii.small),
          ),
          child: Row(
            children: [
              Expanded(
                child: StatColumn(
                  label: '热量',
                  value: '${(entry.calories * ratio).round()}',
                  unit: 'kcal',
                  color: t.accentStrong,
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
        SizedBox(height: t.space.lg),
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
              style: TextButton.styleFrom(foregroundColor: t.warningStrong),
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
