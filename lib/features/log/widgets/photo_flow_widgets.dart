part of '../photo_flow_screen.dart';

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
    final confidenceColor = item.confidence >= 0.75
        ? AppColors.mint
        : item.confidence >= 0.5
        ? AppColors.orange
        : AppColors.red;
    final confidenceLabel = item.confidence >= 0.75
        ? '高'
        : item.confidence >= 0.5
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
    return Container(
      padding: const EdgeInsets.all(AppSpacing.s14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(AppRadii.r20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.name,
                  style: const TextStyle(
                    fontSize: AppFontSizes.s15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.s7,
                  vertical: AppSpacing.s3,
                ),
                decoration: BoxDecoration(
                  color: confidenceColor.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(AppRadii.r99),
                ),
                child: Text(
                  '置信度 $confidenceLabel',
                  style: TextStyle(
                    fontSize: AppFontSizes.s9_5,
                    fontWeight: FontWeight.w600,
                    color: confidenceColor,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.s4),
              GestureDetector(
                onTap: onRemove,
                child: const Padding(
                  padding: EdgeInsets.all(AppSpacing.s4),
                  child: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: AppColors.muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s8),
          Row(
            children: [
              GestureDetector(
                onTap: onEditGrams,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.s9,
                    vertical: AppSpacing.s5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.mint.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(AppRadii.r9),
                    border: Border.all(
                      color: AppColors.mint.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        formatGrams(item.grams),
                        style: const TextStyle(
                          fontSize: AppFontSizes.s11_5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.mint,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.s4),
                      const Icon(
                        Icons.edit_rounded,
                        size: 12,
                        color: AppColors.mint,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.s10),
              Text(
                '${item.calories.round()} kcal',
                style: const TextStyle(
                  fontSize: AppFontSizes.s12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s6),
          Text(
            '蛋白 ${item.proteinG.round()}g · 脂肪 ${item.fatG.round()}g · 碳水 ${item.carbsG.round()}g',
            style: const TextStyle(
              fontSize: AppFontSizes.s9_5,
              color: AppColors.muted,
            ),
          ),
          if (ranges.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.s7),
            Text(
              ranges.join(' · '),
              style: const TextStyle(
                fontSize: AppFontSizes.s10,
                color: AppColors.muted,
              ),
            ),
          ],
          if (item.assumptions.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.s4),
            Text(
              '假设：${item.assumptions.join('；')}',
              style: const TextStyle(
                fontSize: AppFontSizes.s10,
                color: AppColors.muted,
                height: 1.4,
              ),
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
            const SizedBox(height: AppSpacing.s10),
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
                const SizedBox(width: AppSpacing.s10),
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
            const SizedBox(height: AppSpacing.s10),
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
                const SizedBox(width: AppSpacing.s10),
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
            const SizedBox(height: AppSpacing.s10),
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
              const SizedBox(height: AppSpacing.s8),
              Text(
                _error!,
                style: const TextStyle(
                  fontSize: AppFontSizes.s11,
                  color: AppColors.red,
                ),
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
