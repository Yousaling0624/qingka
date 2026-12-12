part of '../log_screen.dart';

class _StatDivider extends StatelessWidget {
  const _StatDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(width: 1, height: 28, color: color);
  }
}

class _MealCard extends StatelessWidget {
  const _MealCard({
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
    final t = context.tokens;
    final total = entries.fold<double>(0, (sum, entry) => sum + entry.calories);
    return AppCard(
      padding: EdgeInsets.fromLTRB(
        t.space.card,
        t.space.md,
        t.space.card,
        entries.isEmpty ? t.space.md : t.space.sm,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: t.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  _mealIcon(mealType),
                  size: 19,
                  color: t.accentStrong,
                ),
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(mealTypeLabel(mealType), style: t.text.bodyStrong),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      entries.isEmpty
                          ? '还没记录'
                          : '${entries.length} 项 · ${total.round()} kcal',
                      style: t.text.caption,
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              AppIconButton(
                icon: Icons.add_rounded,
                tooltip: '添加${mealTypeLabel(mealType)}',
                filled: true,
                size: 36,
                iconSize: 20,
                onTap: onAdd,
              ),
            ],
          ),
          if (entries.isNotEmpty) ...[
            SizedBox(height: t.space.sm),
            for (var i = 0; i < entries.length; i++) ...[
              if (i > 0) SizedBox(height: t.space.sm),
              _EntryRow(
                entry: entries[i],
                onEdit: () => onEdit(entries[i]),
                onDelete: () => onDelete(entries[i]),
              ),
            ],
          ],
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

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.entry,
    required this.onEdit,
    required this.onDelete,
  });

  final MealEntry entry;
  final VoidCallback onEdit;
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
        decoration: BoxDecoration(
          color: t.warningSoft,
          borderRadius: BorderRadius.circular(t.radii.small),
        ),
        child: Icon(
          Icons.delete_outline_rounded,
          color: t.warningStrong,
          size: 20,
        ),
      ),
      onDismissed: (_) => onDelete(),
      child: PressableScale(
        onTap: onEdit,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: t.space.md,
            vertical: t.space.sm + 2,
          ),
          decoration: BoxDecoration(
            color: t.cardMuted,
            borderRadius: BorderRadius.circular(t.radii.small),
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
                      style: t.text.bodyStrong,
                    ),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      '${formatGrams(entry.grams)} · '
                      '蛋白 ${entry.proteinG.round()}g · '
                      '脂肪 ${entry.fatG.round()}g · '
                      '碳水 ${entry.carbsG.round()}g',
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
