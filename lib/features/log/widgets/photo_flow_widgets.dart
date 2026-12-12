part of '../photo_flow_screen.dart';

class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return PressableScale(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(vertical: t.space.xl),
        decoration: BoxDecoration(
          color: selected ? t.accentSoft : t.cardMuted,
          borderRadius: BorderRadius.circular(t.radii.small),
        ),
        child: Column(
          children: [
            Icon(icon, size: 24, color: t.accentStrong),
            SizedBox(height: t.space.sm),
            Text(
              label,
              style: t.text.bodyStrong.copyWith(
                color: selected ? t.accentStrong : t.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AiItemCard extends StatelessWidget {
  const _AiItemCard({
    required this.item,
    required this.onEditGrams,
    required this.onRemove,
  });

  final AiFoodItem item;
  final VoidCallback onEditGrams;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final highConfidence = item.confidence >= 0.75;
    final mediumConfidence = item.confidence >= 0.5;
    final confidenceColor = highConfidence ? t.accentStrong : t.warningStrong;
    final confidenceBackground = highConfidence ? t.accentSoft : t.warningSoft;
    final confidenceLabel = highConfidence
        ? '高'
        : mediumConfidence
        ? '中'
        : '低';
    final ranges = <String>[];
    if (item.gramsMin != null && item.gramsMax != null) {
      ranges.add('份量 ${item.gramsMin!.round()}–${item.gramsMax!.round()}g');
    }
    if (item.caloriesMin != null && item.caloriesMax != null) {
      ranges.add(
        '热量 ${item.caloriesMin!.round()}–${item.caloriesMax!.round()} kcal',
      );
    }
    return BentoCard(
      padding: EdgeInsets.all(t.space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  item.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.bodyStrong,
                ),
              ),
              SizedBox(width: t.space.sm),
              AppTag(
                label: '置信度 $confidenceLabel',
                foreground: confidenceColor,
                background: confidenceBackground,
              ),
              SizedBox(width: t.space.xxs),
              AppIconButton(
                icon: Icons.close_rounded,
                tooltip: '移除',
                size: 30,
                iconSize: 17,
                color: t.textSecondary,
                onTap: onRemove,
              ),
            ],
          ),
          SizedBox(height: t.space.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('份量', style: t.text.caption),
                    SizedBox(height: t.space.xxs),
                    PressableScale(
                      onTap: onEditGrams,
                      child: Container(
                        width: double.infinity,
                        padding: EdgeInsets.symmetric(
                          horizontal: t.space.md,
                          vertical: t.space.sm,
                        ),
                        decoration: BoxDecoration(
                          color: t.accentSoft,
                          borderRadius: BorderRadius.circular(t.radii.small),
                        ),
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                formatGrams(item.grams),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.text.bodyStrong.copyWith(
                                  color: t.accentStrong,
                                ),
                              ),
                            ),
                            SizedBox(width: t.space.xxs),
                            Icon(
                              Icons.edit_rounded,
                              size: 15,
                              color: t.accentStrong,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.md),
              Text('${item.calories.round()} kcal', style: t.text.numberSmall),
            ],
          ),
          SizedBox(height: t.space.sm),
          Text(
            '蛋白 ${item.proteinG.round()}g · 脂肪 ${item.fatG.round()}g · 碳水 ${item.carbsG.round()}g',
            style: t.text.caption,
          ),
          if (ranges.isNotEmpty) ...[
            SizedBox(height: t.space.xxs),
            Text(ranges.join(' · '), style: t.text.caption),
          ],
          if (item.assumptions.isNotEmpty) ...[
            SizedBox(height: t.space.xxs),
            Text(
              '假设：${item.assumptions.join('；')}',
              style: t.text.caption.copyWith(height: 1.4),
            ),
          ],
        ],
      ),
    );
  }
}

class _GramsDialog extends StatefulWidget {
  const _GramsDialog({required this.title, required this.initial});

  final String title;
  final String initial;

  @override
  State<_GramsDialog> createState() => _GramsDialogState();
}

class _GramsDialogState extends State<_GramsDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: '可食部分', suffixText: 'g'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, double.tryParse(_controller.text.trim())),
          child: const Text('确定'),
        ),
      ],
    );
  }
}

class _ManualItemDialog extends StatefulWidget {
  const _ManualItemDialog();

  @override
  State<_ManualItemDialog> createState() => _ManualItemDialogState();
}

class _ManualItemDialogState extends State<_ManualItemDialog> {
  final _name = TextEditingController();
  final _grams = TextEditingController(text: '100');
  final _calories = TextEditingController();
  final _protein = TextEditingController();
  final _fat = TextEditingController();
  final _carbs = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _grams.dispose();
    _calories.dispose();
    _protein.dispose();
    _fat.dispose();
    _carbs.dispose();
    super.dispose();
  }

  void _submit() {
    final itemName = _name.text.trim();
    final itemGrams = double.tryParse(_grams.text.trim());
    final itemCalories = double.tryParse(_calories.text.trim());
    if (itemName.isEmpty ||
        itemGrams == null ||
        itemGrams <= 0 ||
        itemCalories == null ||
        itemCalories <= 0) {
      setState(() => _error = '请填写名称、份量和热量');
      return;
    }
    Navigator.pop(
      context,
      AiFoodItem(
        name: itemName,
        grams: itemGrams,
        calories: itemCalories,
        proteinG: double.tryParse(_protein.text.trim()) ?? 0,
        fatG: double.tryParse(_fat.text.trim()) ?? 0,
        carbsG: double.tryParse(_carbs.text.trim()) ?? 0,
        sodiumMg: 0,
        confidence: 1,
        assumptions: const ['手动补充'],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AlertDialog(
      title: const Text('补充一项'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(labelText: '食物名称'),
            ),
            SizedBox(height: t.space.md),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _grams,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '份量',
                      suffixText: 'g',
                    ),
                  ),
                ),
                SizedBox(width: t.space.sm),
                Expanded(
                  child: TextField(
                    controller: _calories,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '热量',
                      suffixText: 'kcal',
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: t.space.md),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _protein,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '蛋白',
                      suffixText: 'g',
                    ),
                  ),
                ),
                SizedBox(width: t.space.sm),
                Expanded(
                  child: TextField(
                    controller: _fat,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '脂肪',
                      suffixText: 'g',
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: t.space.md),
            TextField(
              controller: _carbs,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: '碳水',
                suffixText: 'g',
              ),
            ),
            if (_error != null) ...[
              SizedBox(height: t.space.sm),
              Text(
                _error!,
                style: t.text.caption.copyWith(color: t.warningStrong),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('添加')),
      ],
    );
  }
}
