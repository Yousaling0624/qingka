part of '../log_screen.dart';

/// Horizontal week pager. Each page is one Monday-first calendar week; tapping
/// a day selects it, while swiping only moves the visible week.
class _WeekPager extends ConsumerStatefulWidget {
  const _WeekPager({required this.selectedDay, required this.onSelect});

  final DateTime selectedDay;
  final ValueChanged<DateTime> onSelect;

  @override
  ConsumerState<_WeekPager> createState() => _WeekPagerState();
}

class _WeekPagerState extends ConsumerState<_WeekPager> {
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
    final t = context.tokens;
    final today = startOfDay(ref.watch(clockProvider)());
    final caption = t.text.caption;
    final weekdayHeight =
        MediaQuery.textScalerOf(context).scale(caption.fontSize ?? 0) *
        (caption.height ?? 1);
    // Grow with the caption line at large text scales; the extra xxs keeps
    // the original 78dp breathing room at 1.0 scale.
    final height =
        AppSpacing.s44 + AppSpacing.s4 + t.space.xxs * 3 + weekdayHeight;
    return SizedBox(
      height: height.ceilToDouble(),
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
                width: AppSpacing.s44,
                height: AppSpacing.s44,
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
              width: AppSpacing.s4,
              height: AppSpacing.s4,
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
  final double? targetCalories;
  final double remaining;
  final double progress;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasTarget = targetCalories != null;
    final over = remaining < 0;
    final remainingColor = !hasTarget
        ? t.textSecondary
        : over
        ? t.warningStrong
        : t.accentStrong;
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.25;
    final hero = _SummaryHero(
      label: over ? '超出' : '剩余',
      value: hasTarget ? formatNutrient(remaining.abs()) : '暂无',
      unit: hasTarget ? 'kcal' : null,
      color: remainingColor,
    );
    final facts = _SummaryFacts(
      intake: formatNutrient(intake),
      target: hasTarget ? formatNutrient(targetCalories!) : '暂无',
      hasTarget: hasTarget,
      align: stacked ? CrossAxisAlignment.start : CrossAxisAlignment.end,
    );

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (stacked) ...[
            hero,
            SizedBox(height: t.space.md),
            facts,
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: hero),
                SizedBox(width: t.space.md),
                facts,
              ],
            ),
          SizedBox(height: t.space.lg),
          ProgressBar(value: progress, color: accent, height: t.space.xs),
        ],
      ),
    );
  }
}

class _SummaryHero extends StatelessWidget {
  const _SummaryHero({
    required this.label,
    required this.value,
    required this.unit,
    required this.color,
  });

  final String label;
  final String value;
  final String? unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: t.text.captionStrong),
        SizedBox(height: t.space.xxs),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.text.numberLarge.copyWith(color: color),
              ),
            ),
            if (unit != null) ...[
              SizedBox(width: t.space.xs),
              Text(unit!, style: t.text.unit),
            ],
          ],
        ),
      ],
    );
  }
}

class _SummaryFacts extends StatelessWidget {
  const _SummaryFacts({
    required this.intake,
    required this.target,
    required this.hasTarget,
    required this.align,
  });

  final String intake;
  final String target;
  final bool hasTarget;
  final CrossAxisAlignment align;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: align,
      children: [
        _SummaryMetric(label: '摄入', value: intake, unit: 'kcal'),
        SizedBox(height: t.space.xs),
        _SummaryMetric(
          label: '目标',
          value: target,
          unit: hasTarget ? 'kcal' : null,
        ),
      ],
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.label,
    required this.value,
    required this.unit,
  });

  final String label;
  final String value;
  final String? unit;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(label, style: t.text.caption),
        SizedBox(width: t.space.sm),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.numberSmall,
          ),
        ),
        if (unit != null) ...[
          SizedBox(width: t.space.xxs),
          Text(unit!, style: t.text.nav),
        ],
      ],
    );
  }
}

/// Compact quick-entry strip on the log page: camera, one-line AI log,
/// barcode scan and food search all start from here for the selected day.
class _QuickLogBar extends StatelessWidget {
  const _QuickLogBar({
    required this.onCamera,
    required this.onDescribe,
    required this.onScan,
    required this.onSearch,
  });

  final VoidCallback onCamera;
  final VoidCallback onDescribe;
  final VoidCallback onScan;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return BentoCard(
      padding: EdgeInsets.symmetric(
        horizontal: t.space.xs,
        vertical: t.space.xxs,
      ),
      child: Row(
        children: [
          Expanded(
            child: _QuickLogAction(
              icon: Icons.photo_camera_rounded,
              color: t.accentStrong,
              label: '拍照',
              semanticLabel: '拍照识别',
              onTap: onCamera,
            ),
          ),
          Expanded(
            child: _QuickLogAction(
              icon: Icons.auto_awesome_rounded,
              color: t.featureAi,
              label: '一句话',
              semanticLabel: '一句话记录',
              onTap: onDescribe,
            ),
          ),
          Expanded(
            child: _QuickLogAction(
              icon: Icons.qr_code_scanner_rounded,
              color: t.protein,
              label: '扫码',
              semanticLabel: '扫码添加',
              onTap: onScan,
            ),
          ),
          Expanded(
            child: _QuickLogAction(
              icon: Icons.search_rounded,
              color: t.carbs,
              label: '搜索',
              semanticLabel: '搜索添加食物',
              onTap: onSearch,
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickLogAction extends StatelessWidget {
  const _QuickLogAction({
    required this.icon,
    required this.color,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: PressableScale(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: t.space.xs),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FeatureIcon(
                icon: icon,
                color: color,
                size: AppSpacing.s32,
                iconSize: AppSpacing.s18,
              ),
              SizedBox(height: t.space.xs),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.text.captionStrong.copyWith(color: t.textPrimary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CopyPreviousDayCard extends StatelessWidget {
  const _CopyPreviousDayCard({
    required this.previousDay,
    required this.entries,
    required this.onCopy,
  });

  final DateTime previousDay;
  final List<MealEntry> entries;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final total = entries.fold<double>(0, (sum, entry) => sum + entry.calories);
    return BentoCard(
      padding: EdgeInsets.symmetric(
        horizontal: t.space.lg,
        vertical: t.space.md,
      ),
      onTap: onCopy,
      semanticLabel:
          '复制前一天的记录，${formatDateCn(previousDay)}，${entries.length} 条，'
          '${formatNutrient(total)} 千卡',
      child: Row(
        children: [
          FeatureIcon(
            icon: Icons.content_copy_rounded,
            color: t.accentStrong,
            size: AppSpacing.s32,
            iconSize: AppSpacing.s18,
          ),
          SizedBox(width: t.space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('复制前一天的记录', style: t.text.bodyStrong),
                SizedBox(height: t.space.xxxs),
                Text(
                  '${formatDateCn(previousDay)} · ${entries.length} 条 · '
                  '${formatNutrient(total)} kcal',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.caption,
                ),
              ],
            ),
          ),
          SizedBox(width: t.space.sm),
          Icon(Icons.chevron_right_rounded, size: 18, color: t.textTertiary),
        ],
      ),
    );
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
    final addButton = _MealAddButton(mealType: mealType, onTap: onAdd);

    if (entries.isEmpty) {
      // The whole empty row is the tap target, so an unlogged meal is one
      // comfortable press instead of hunting for a small plus.
      return Tooltip(
        message: '添加${mealTypeLabel(mealType)}',
        child: PressableScale(
          onTap: onAdd,
          child: Container(
            constraints: const BoxConstraints(
              minHeight: AppMetrics.compactRowHeight,
            ),
            padding: EdgeInsets.only(left: t.space.lg, right: t.space.md),
            child: Row(
              children: [
                Text(mealTypeLabel(mealType), style: t.text.bodyStrong),
                SizedBox(width: t.space.sm),
                Expanded(child: Text('还没记录', style: t.text.caption)),
                const _MealAddCircle(),
              ],
            ),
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
            padding: EdgeInsets.only(left: t.space.lg, right: t.space.sm),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    mealTypeLabel(mealType),
                    style: t.text.bodyStrong,
                  ),
                ),
                Text(
                  '${formatNutrient(total)} kcal',
                  style: t.text.captionStrong,
                ),
                SizedBox(width: t.space.xs),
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

class _MealAddCircle extends StatelessWidget {
  const _MealAddCircle();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      width: AppSpacing.s32,
      height: AppSpacing.s32,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: t.cardMuted, shape: BoxShape.circle),
      child: Icon(
        Icons.add_rounded,
        size: AppSpacing.s18,
        color: t.textSecondary,
      ),
    );
  }
}

class _MealAddButton extends StatelessWidget {
  const _MealAddButton({required this.mealType, required this.onTap});

  final String mealType;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '添加${mealTypeLabel(mealType)}',
      child: PressableScale(
        onTap: onTap,
        child: const SizedBox(
          width: AppSpacing.s44,
          height: AppSpacing.s44,
          child: Center(child: _MealAddCircle()),
        ),
      ),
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
                      formatPortion(
                        grams: entry.grams,
                        unitLabel: entry.unitLabel,
                        unitAmount: entry.unitAmount,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.text.caption,
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              Text(
                '${formatNutrient(entry.calories)} kcal',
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
      color: t.textSecondary,
      size: AppSpacing.s40,
      iconSize: AppSpacing.s20,
    );
    final path = entry.photoPath;
    if (path == null || path.isEmpty) return fallback;
    // Avoid existsSync(): a missing/corrupt file falls through to
    // errorBuilder, and decoding at the tile size keeps every row cheap.
    return ClipRRect(
      borderRadius: BorderRadius.circular(t.radii.iconTile),
      child: Image.file(
        File(path),
        width: AppSpacing.s40,
        height: AppSpacing.s40,
        cacheWidth: 120,
        cacheHeight: 120,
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
          '${formatNutrient(entry.calories)} kcal',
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
          title: '再记一次',
          subtitle: '按同样份量记到今天',
          leading: Icon(Icons.replay_rounded, size: 20, color: t.accentStrong),
          onTap: () => Navigator.of(context).pop(_EntryAction.repeat),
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
  late final TextEditingController _amount;
  late final TextEditingController _unitGrams;
  late final TextEditingController _calories;
  late final TextEditingController _protein;
  late final TextEditingController _fat;
  late final TextEditingController _carbs;
  late final TextEditingController _sodium;
  late final List<FoodUnit> _units;
  final Map<String, String> _unitGramsTexts = {};
  final Set<String> _editedUnitLabels = {};
  FoodUnit? _unit;
  late final double _baseGrams;
  late final double _baseCalories;
  late final double _baseProtein;
  late final double _baseFat;
  late final double _baseCarbs;
  late final double _baseSodium;
  bool _manualNutrition = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    _baseGrams = entry.grams > 0 ? entry.grams : 1;
    _baseCalories = entry.calories;
    _baseProtein = entry.proteinG;
    _baseFat = entry.fatG;
    _baseCarbs = entry.carbsG;
    _baseSodium = entry.sodiumMg;

    final snapshot = _snapshotUnit(entry);
    _unit = snapshot;
    _units = snapshot == null ? <FoodUnit>[] : [snapshot];
    if (snapshot != null) {
      _unitGramsTexts[snapshot.label] = formatEditableNumber(snapshot.grams);
    }
    _unitGrams = TextEditingController(
      text: snapshot == null ? '' : formatEditableNumber(snapshot.grams),
    );
    final amount = snapshot == null
        ? entry.grams
        : (entry.unitAmount ?? entry.grams / snapshot.grams);
    _amount = TextEditingController(text: formatEditableNumber(amount));
    _calories = TextEditingController(
      text: formatEditableNumber(entry.calories),
    );
    _protein = TextEditingController(
      text: formatEditableNumber(entry.proteinG),
    );
    _fat = TextEditingController(text: formatEditableNumber(entry.fatG));
    _carbs = TextEditingController(text: formatEditableNumber(entry.carbsG));
    _sodium = TextEditingController(text: formatEditableNumber(entry.sodiumMg));
    _loadUnits();
  }

  static FoodUnit? _snapshotUnit(MealEntry entry) {
    final label = entry.unitLabel.trim();
    final grams = entry.unitGrams;
    if (label.isEmpty || grams == null || grams <= 0) return null;
    return FoodUnit(label: label, grams: grams);
  }

  Future<void> _loadUnits() async {
    final foodId = widget.entry.foodId;
    if (foodId == null) return;
    final food = await ref.read(foodRepositoryProvider).getById(foodId);
    if (!mounted || food == null) return;
    final units = resolveFoodUnits(
      unitsJson: food.unitsJson,
      portionLabel: food.portionLabel,
      portionGrams: food.defaultPortionGrams,
    );
    if (units.isEmpty) return;
    setState(() {
      // The entry's unit snapshot (e.g. 1 碗 = 320 g) is what the user actually
      // recorded; library defaults must not overwrite it when merging options.
      final current = _unit;
      final snapshot = _snapshotUnit(widget.entry);
      final merged = <FoodUnit>[];
      if (snapshot != null) {
        final text = _unitGramsTexts[snapshot.label];
        final grams =
            (text != null ? parseInputNumber(text) : null) ?? snapshot.grams;
        merged.add(FoodUnit(label: snapshot.label, grams: grams));
      }
      for (final unit in units) {
        if (merged.any((existing) => existing.label == unit.label)) continue;
        final edited = _editedUnitLabels.contains(unit.label)
            ? parseInputNumber(_unitGramsTexts[unit.label] ?? '')
            : null;
        merged.add(
          edited != null && validateUnitGrams(edited) == null
              ? FoodUnit(label: unit.label, grams: edited)
              : unit,
        );
      }
      _units
        ..clear()
        ..addAll(merged);
      if (current != null) {
        for (final option in _units) {
          if (option.label == current.label) {
            _unit = option;
            break;
          }
        }
      }
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _unitGrams.dispose();
    _calories.dispose();
    _protein.dispose();
    _fat.dispose();
    _carbs.dispose();
    _sodium.dispose();
    super.dispose();
  }

  double? get _amountValue => parseInputNumber(_amount.text);

  double? get _currentUnitGrams =>
      _unit == null ? null : parseInputNumber(_unitGrams.text);

  double? get _gramsValue {
    final amount = _amountValue;
    if (amount == null) return null;
    final unit = _unit;
    if (unit == null) return amount;
    final perUnit = _currentUnitGrams;
    if (perUnit == null || validateUnitGrams(perUnit) != null) return null;
    return amount * perUnit;
  }

  double? get _caloriesValue => parseInputNumber(_calories.text);
  double? get _proteinValue => parseInputNumber(_protein.text);
  double? get _fatValue => parseInputNumber(_fat.text);
  double? get _carbsValue => parseInputNumber(_carbs.text);
  double? get _sodiumValue => parseInputNumber(_sodium.text);

  String? get _unitGramsError =>
      _unit == null ? null : validateUnitGrams(_currentUnitGrams);

  String? get _portionError {
    final unitError = _unitGramsError;
    if (unitError != null) return unitError;
    return validatePortionGrams(_gramsValue);
  }

  String? get _nutritionError {
    final errors = [
      validateNutrient(_caloriesValue, label: '热量', max: 100000),
      validateNutrient(_proteinValue, label: '蛋白质', max: 10000),
      validateNutrient(_fatValue, label: '脂肪', max: 10000),
      validateNutrient(_carbsValue, label: '碳水', max: 10000),
      validateNutrient(_sodiumValue, label: '钠', max: 1000000),
    ];
    for (final error in errors) {
      if (error != null) return error;
    }
    return null;
  }

  void _recalculateFromPortion() {
    final grams = _gramsValue;
    if (grams == null || validatePortionGrams(grams) != null) return;
    final scale = grams / _baseGrams;
    _calories.text = formatEditableNumber(_baseCalories * scale);
    _protein.text = formatEditableNumber(_baseProtein * scale);
    _fat.text = formatEditableNumber(_baseFat * scale);
    _carbs.text = formatEditableNumber(_baseCarbs * scale);
    _sodium.text = formatEditableNumber(_baseSodium * scale);
  }

  void _onPortionChanged() {
    setState(() {
      if (!_manualNutrition) _recalculateFromPortion();
    });
  }

  void _onUnitGramsChanged(String value) {
    final unit = _unit;
    if (unit != null) {
      _unitGramsTexts[unit.label] = value;
      _editedUnitLabels.add(unit.label);
    }
    setState(() {
      if (!_manualNutrition) _recalculateFromPortion();
    });
  }

  void _selectUnit(FoodUnit? unit) {
    final grams = _gramsValue;
    final previous = _unit;
    setState(() {
      if (previous != null) {
        _unitGramsTexts[previous.label] = _unitGrams.text;
      }
      _unit = unit;
      if (unit == null) {
        if (grams != null) _amount.text = formatEditableNumber(grams);
      } else {
        final savedText = _unitGramsTexts[unit.label];
        final savedGrams = savedText == null
            ? null
            : parseInputNumber(savedText);
        final nextUnitGrams =
            savedGrams != null && validateUnitGrams(savedGrams) == null
            ? savedGrams
            : unit.grams;
        _unitGrams.text = formatEditableNumber(nextUnitGrams);
        if (grams != null && nextUnitGrams > 0) {
          _amount.text = formatEditableNumber(grams / nextUnitGrams);
        }
      }
      if (!_manualNutrition) _recalculateFromPortion();
    });
  }

  void _resetNutrition() {
    setState(() {
      _manualNutrition = false;
      _recalculateFromPortion();
    });
  }

  void _onNutritionChanged(String _) {
    setState(() => _manualNutrition = true);
  }

  Widget _numberField({
    required TextEditingController controller,
    required String label,
    required String suffix,
    required int maxIntegerDigits,
    required int maxDecimalDigits,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        DecimalTextInputFormatter(
          maxIntegerDigits: maxIntegerDigits,
          maxDecimalDigits: maxDecimalDigits,
        ),
      ],
      decoration: InputDecoration(
        labelText: label,
        suffixText: suffix,
        isDense: true,
      ),
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final entry = widget.entry;
    final portionError = _portionError;
    final nutritionError = _nutritionError;
    final canSave = !_saving && portionError == null && nutritionError == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('修改记录', style: t.text.section),
        SizedBox(height: t.space.xxs),
        Text(
          '${mealTypeLabel(entry.mealType)} · ${formatTime(entry.eatenAt)}',
          style: t.text.caption,
        ),
        SizedBox(height: t.space.lg),
        Text(entry.name, style: t.text.bodyStrong),
        SizedBox(height: t.space.md),
        if (_units.isNotEmpty) ...[
          Text('单位', style: t.text.captionStrong),
          SizedBox(height: t.space.xs),
          Wrap(
            spacing: t.space.sm,
            runSpacing: t.space.sm,
            children: [
              GlassPill(
                label: '克',
                selected: _unit == null,
                onTap: () => _selectUnit(null),
              ),
              for (final unit in _units)
                GlassPill(
                  label: unit.label,
                  selected: _unit == unit,
                  onTap: () => _selectUnit(unit),
                ),
            ],
          ),
          SizedBox(height: t.space.sm),
        ],
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: const [
            DecimalTextInputFormatter(maxIntegerDigits: 5),
          ],
          decoration: InputDecoration(
            labelText: '份量',
            suffixText: _unit?.label ?? 'g',
            errorText: _amount.text.isEmpty || _unitGramsError != null
                ? null
                : portionError,
            helperText: _unit == null
                ? '原记录 ${formatGrams(entry.grams)}'
                : null,
            helperMaxLines: 2,
          ),
          onChanged: (_) => _onPortionChanged(),
        ),
        if (_unit != null) ...[
          SizedBox(height: t.space.sm),
          UnitGramsInput(
            unitLabel: _unit!.label,
            controller: _unitGrams,
            errorText: _unitGramsError,
            onChanged: _onUnitGramsChanged,
          ),
        ],
        if (_unit != null && _gramsValue != null && portionError == null)
          Padding(
            padding: EdgeInsets.only(top: t.space.xxs),
            child: Text(
              '≈ ${formatGrams(_gramsValue!)}',
              style: t.text.caption.copyWith(color: t.textSecondary),
            ),
          ),
        SizedBox(height: t.space.lg),
        Row(
          children: [
            Text('营养', style: t.text.captionStrong),
            const Spacer(),
            if (_manualNutrition)
              TextButton(
                onPressed: _saving ? null : _resetNutrition,
                child: const Text('按份量重算'),
              ),
          ],
        ),
        Container(
          padding: EdgeInsets.all(t.space.md),
          decoration: BoxDecoration(
            color: t.cardMuted,
            borderRadius: BorderRadius.circular(t.radii.small),
          ),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _numberField(
                      controller: _calories,
                      label: '热量',
                      suffix: 'kcal',
                      maxIntegerDigits: 6,
                      maxDecimalDigits: 4,
                      onChanged: _onNutritionChanged,
                    ),
                  ),
                  SizedBox(width: t.space.sm),
                  Expanded(
                    child: _numberField(
                      controller: _protein,
                      label: '蛋白质',
                      suffix: 'g',
                      maxIntegerDigits: 5,
                      maxDecimalDigits: 4,
                      onChanged: _onNutritionChanged,
                    ),
                  ),
                ],
              ),
              SizedBox(height: t.space.sm),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _numberField(
                      controller: _fat,
                      label: '脂肪',
                      suffix: 'g',
                      maxIntegerDigits: 5,
                      maxDecimalDigits: 4,
                      onChanged: _onNutritionChanged,
                    ),
                  ),
                  SizedBox(width: t.space.sm),
                  Expanded(
                    child: _numberField(
                      controller: _carbs,
                      label: '碳水',
                      suffix: 'g',
                      maxIntegerDigits: 5,
                      maxDecimalDigits: 4,
                      onChanged: _onNutritionChanged,
                    ),
                  ),
                ],
              ),
              SizedBox(height: t.space.sm),
              _numberField(
                controller: _sodium,
                label: '钠',
                suffix: 'mg',
                maxIntegerDigits: 7,
                maxDecimalDigits: 1,
                onChanged: _onNutritionChanged,
              ),
              if (nutritionError != null) ...[
                SizedBox(height: t.space.xs),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    nutritionError,
                    style: t.text.caption.copyWith(color: t.warningStrong),
                  ),
                ),
              ],
            ],
          ),
        ),
        SizedBox(height: t.space.xs),
        Text(
          _manualNutrition
              ? '营养已手动调整；改份量或单份克重不会覆盖，可点「按份量重算」恢复。'
              : '改份量或单份克重会自动按比例重算营养，也可以直接改营养数值。',
          style: t.text.caption,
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
                          .read(mealLogRepositoryProvider)
                          .deleteEntry(entry.id);
                      if (!context.mounted) return;
                      Navigator.of(context).pop();
                    },
              style: TextButton.styleFrom(foregroundColor: t.warningStrong),
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('删除'),
            ),
            const Spacer(),
            FilledButton(
              onPressed: canSave ? _save : null,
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

  Future<void> _save() async {
    final grams = _gramsValue;
    final portionError = _portionError;
    if (portionError != null) {
      showAppSnack(context, portionError, error: true);
      return;
    }
    final nutritionError = _nutritionError;
    if (nutritionError != null) {
      showAppSnack(context, nutritionError, error: true);
      return;
    }
    final entry = widget.entry;
    final unit = _unit;
    final perUnit = unit == null ? null : _currentUnitGrams;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(mealLogRepositoryProvider)
          .updateEntry(
            entryId: entry.id,
            grams: grams!,
            unitLabel: unit?.label ?? '',
            unitGrams: perUnit,
            unitAmount: unit == null ? null : _amountValue,
            calories: _caloriesValue!,
            proteinG: _proteinValue!,
            fatG: _fatValue!,
            carbsG: _carbsValue!,
            sodiumMg: _sodiumValue!,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('记录已更新')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '更新失败：$e', error: true);
    }
  }
}
