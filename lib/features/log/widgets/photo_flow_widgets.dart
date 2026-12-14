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

class _AiItemCard extends StatefulWidget {
  const _AiItemCard({
    super.key,
    required this.item,
    required this.onEdit,
    required this.onEditGrams,
    required this.onRemove,
    required this.onSplit,
  });

  final AiFoodItem item;
  final VoidCallback onEdit;
  final VoidCallback onEditGrams;
  final VoidCallback onRemove;
  final VoidCallback onSplit;

  @override
  State<_AiItemCard> createState() => _AiItemCardState();
}

class _AiItemCardState extends State<_AiItemCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final item = widget.item;
    final onEdit = widget.onEdit;
    final onEditGrams = widget.onEditGrams;
    final onRemove = widget.onRemove;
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
      ranges.add(
        '份量 ${formatNutrient(item.gramsMin!)}–'
        '${formatNutrient(item.gramsMax!)}g',
      );
    }
    if (item.caloriesMin != null && item.caloriesMax != null) {
      ranges.add(
        '热量 ${formatNutrient(item.caloriesMin!)}–'
        '${formatNutrient(item.caloriesMax!)} kcal',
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
                child: PressableScale(
                  onTap: onEdit,
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: t.space.xxxs),
                    child: Text(
                      item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: t.text.bodyStrong,
                    ),
                  ),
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
                icon: Icons.edit_rounded,
                tooltip: '修改识别结果',
                size: 30,
                iconSize: 16,
                color: t.textSecondary,
                onTap: onEdit,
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
              Text(
                '${formatNutrient(item.calories)} kcal',
                style: t.text.numberSmall,
              ),
            ],
          ),
          SizedBox(height: t.space.sm),
          Text(
            '蛋白 ${formatNutrient(item.proteinG)}g · 脂肪 ${formatNutrient(item.fatG)}g · '
            '碳水 ${formatNutrient(item.carbsG)}g',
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
          if (item.components.isNotEmpty) ...[
            SizedBox(height: t.space.sm),
            Divider(height: 1, color: t.divider),
            SizedBox(height: t.space.xs),
            Row(
              children: [
                Expanded(
                  child: PressableScale(
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: t.space.xxs),
                      child: Row(
                        children: [
                          Icon(
                            _expanded
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 18,
                            color: t.textSecondary,
                          ),
                          SizedBox(width: t.space.xxs),
                          Expanded(
                            child: Text(
                              _expanded
                                  ? '收起明细'
                                  : '包含 ${item.components.length} 项 · 查看明细',
                              style: t.text.captionStrong,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: widget.onSplit,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 30),
                    padding: EdgeInsets.symmetric(horizontal: t.space.xs),
                  ),
                  child: const Text('拆分为明细'),
                ),
              ],
            ),
            if (_expanded)
              Padding(
                padding: EdgeInsets.only(top: t.space.xxs),
                child: Column(
                  children: [
                    for (final component in item.components)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: t.space.xxs),
                        child: Row(
                          children: [
                            Container(
                              width: 4,
                              height: 4,
                              decoration: BoxDecoration(
                                color: t.accent,
                                shape: BoxShape.circle,
                              ),
                            ),
                            SizedBox(width: t.space.xs),
                            Expanded(
                              child: Text(
                                component.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.text.caption,
                              ),
                            ),
                            SizedBox(width: t.space.xs),
                            Text(
                              '${formatGrams(component.grams)} · '
                              '${formatNutrient(component.calories)} kcal',
                              style: t.text.caption.copyWith(
                                color: t.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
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

class _AddItemSheet extends ConsumerStatefulWidget {
  const _AddItemSheet();

  @override
  ConsumerState<_AddItemSheet> createState() => _AddItemSheetState();
}

class _AddItemSheetState extends ConsumerState<_AddItemSheet> {
  final _name = TextEditingController();
  final _grams = TextEditingController(text: '100');
  final _calories = TextEditingController();
  final _protein = TextEditingController();
  final _fat = TextEditingController();
  final _carbs = TextEditingController();
  final _sodium = TextEditingController();
  AiFoodItem? _item;
  String? _source;
  String? _error;
  bool _loading = false;
  bool _manual = false;

  @override
  void dispose() {
    _name.dispose();
    _grams.dispose();
    _calories.dispose();
    _protein.dispose();
    _fat.dispose();
    _carbs.dispose();
    _sodium.dispose();
    super.dispose();
  }

  double _value(TextEditingController controller) =>
      double.tryParse(controller.text.trim()) ?? 0;

  void _nameChanged(String value) {
    final item = _item;
    if (item != null && item.name.trim() != value.trim()) {
      setState(() {
        _item = null;
        _source = null;
        _error = null;
      });
    }
  }

  void _gramsChanged(String value) {
    final item = _item;
    if (item == null) return;
    final grams = double.tryParse(value.trim());
    if (grams == null || grams <= 0 || grams > 3000) return;
    setState(() {
      final scaled = item.scaledTo(grams);
      _item = scaled;
      if (_manual) _fillManual(scaled);
    });
  }

  void _fillManual(AiFoodItem item) {
    _calories.text = formatEditableNumber(item.calories);
    _protein.text = formatEditableNumber(item.proteinG);
    _fat.text = formatEditableNumber(item.fatG);
    _carbs.text = formatEditableNumber(item.carbsG);
    _sodium.text = formatEditableNumber(item.sodiumMg);
  }

  void _toggleManual() {
    setState(() {
      _manual = !_manual;
      if (_manual) {
        final item = _item;
        if (item != null) _fillManual(item);
      }
    });
  }

  Future<void> _estimate() async {
    if (_loading) return;
    final name = _name.text.trim();
    final grams = double.tryParse(_grams.text.trim());
    if (name.isEmpty) {
      setState(() => _error = '先输入菜名');
      return;
    }
    if (grams == null || grams <= 0 || grams > 3000) {
      setState(() => _error = '份量请输入 1–3000g');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final config = await ref.read(aiConfigProvider.future);
      final result = await ref
          .read(foodLibraryServiceProvider)
          .lookupByName(name: name, grams: grams, config: config);
      if (!mounted) return;
      if (result == null) {
        setState(() {
          _loading = false;
          _error = config.isChatReady
              ? '暂时无法估算这道菜，请稍后再试。'
              : '本地食物库没有这道菜，且 AI 未启用或未配置。可到「我的 → AI 功能」检查后重试。';
        });
        return;
      }
      setState(() {
        _loading = false;
        _item = result.item;
        _source = result.fromLibrary
            ? '本地食物库 · ${foodSourceInfo(result.source).shortLabel}'
            : 'AI 估算';
        _error = null;
        if (_manual) _fillManual(result.item);
      });
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '估算失败：$e';
      });
    }
  }

  void _submit() {
    final name = _name.text.trim();
    final grams = double.tryParse(_grams.text.trim());
    if (name.isEmpty) {
      setState(() => _error = '先输入菜名');
      return;
    }
    if (grams == null || grams <= 0 || grams > 3000) {
      setState(() => _error = '份量请输入 1–3000g');
      return;
    }

    if (_manual) {
      final calories = _value(_calories);
      final protein = _value(_protein);
      final fat = _value(_fat);
      final carbs = _value(_carbs);
      final sodium = _value(_sodium);
      if (calories <= 0 || [protein, fat, carbs, sodium].any((v) => v < 0)) {
        setState(() => _error = '热量需要大于 0，其余营养值不能是负数');
        return;
      }
      Navigator.pop(
        context,
        AiFoodItem(
          name: name,
          grams: grams,
          calories: calories,
          proteinG: protein,
          fatG: fat,
          carbsG: carbs,
          sodiumMg: sodium,
          confidence: 1,
          assumptions: const ['手动补充'],
        ),
      );
      return;
    }

    final item = _item;
    if (item == null) return;
    Navigator.pop(context, item);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final item = _item;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('补充一项', style: t.text.section),
        SizedBox(height: t.space.xxxs),
        Text('输入菜名和份量，AI 或本地食物库会估算营养，不用自己填数值。', style: t.text.caption),
        SizedBox(height: t.space.lg),
        TextField(
          controller: _name,
          autofocus: true,
          textInputAction: TextInputAction.next,
          onChanged: _nameChanged,
          decoration: const InputDecoration(
            labelText: '食物名称',
            hintText: '例如：番茄鱼片',
          ),
        ),
        SizedBox(height: t.space.md),
        TextField(
          controller: _grams,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: _gramsChanged,
          decoration: const InputDecoration(labelText: '份量', suffixText: 'g'),
        ),
        if (_error != null) ...[
          SizedBox(height: t.space.sm),
          InlineNotice(
            message: _error!,
            icon: Icons.info_outline_rounded,
            color: t.warningStrong,
          ),
        ],
        if (item != null) ...[
          SizedBox(height: t.space.md),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(t.space.md),
            decoration: BoxDecoration(
              color: t.cardMuted,
              borderRadius: BorderRadius.circular(t.radii.small),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(item.name, style: t.text.bodyStrong)),
                    if (_source != null)
                      AppTag(
                        label: _source!,
                        foreground: t.accentStrong,
                        background: t.accentSoft,
                      ),
                  ],
                ),
                SizedBox(height: t.space.xxs),
                Text(
                  '${formatGrams(item.grams)} · ${formatNutrient(item.calories)} kcal',
                  style: t.text.body,
                ),
                SizedBox(height: t.space.xxs),
                Text(
                  '蛋白 ${formatNutrient(item.proteinG)}g · '
                  '脂肪 ${formatNutrient(item.fatG)}g · '
                  '碳水 ${formatNutrient(item.carbsG)}g · '
                  '钠 ${formatNutrient(item.sodiumMg)}mg',
                  style: t.text.caption,
                ),
                if (item.assumptions.isNotEmpty) ...[
                  SizedBox(height: t.space.xxs),
                  Text(
                    '假设：${item.assumptions.join('；')}',
                    style: t.text.caption.copyWith(height: 1.4),
                  ),
                ],
              ],
            ),
          ),
        ],
        Center(
          child: TextButton(
            onPressed: _loading ? null : _toggleManual,
            child: Text(_manual ? '收起手动填写' : 'AI 不可用时手动填写营养'),
          ),
        ),
        if (_manual) ...[
          SizedBox(height: t.space.xs),
          Row(
            children: [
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
              SizedBox(width: t.space.sm),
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
            ],
          ),
          SizedBox(height: t.space.md),
          Row(
            children: [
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
              SizedBox(width: t.space.sm),
              Expanded(
                child: TextField(
                  controller: _carbs,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: '碳水',
                    suffixText: 'g',
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.md),
          TextField(
            controller: _sodium,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: '钠', suffixText: 'mg'),
          ),
        ],
        SizedBox(height: t.space.lg),
        PillButton(
          label: item == null ? '估算营养' : '重新估算',
          icon: Icons.auto_awesome_rounded,
          style: PillButtonStyle.secondary,
          expand: true,
          loading: _loading,
          onPressed: _loading ? null : _estimate,
        ),
        SizedBox(height: t.space.lg),
        Row(
          children: [
            Expanded(
              child: PillButton(
                label: '取消',
                style: PillButtonStyle.secondary,
                height: AppMetrics.primaryButtonHeight,
                expand: true,
                onPressed: _loading ? null : () => Navigator.pop(context),
              ),
            ),
            SizedBox(width: t.space.md),
            Expanded(
              child: PillButton(
                label: '添加',
                style: PillButtonStyle.primary,
                height: AppMetrics.primaryButtonHeight,
                expand: true,
                onPressed: item == null && !_manual ? null : _submit,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _EditItemSheet extends ConsumerStatefulWidget {
  const _EditItemSheet({required this.item});

  final AiFoodItem item;

  @override
  ConsumerState<_EditItemSheet> createState() => _EditItemSheetState();
}

class _EditItemSheetState extends ConsumerState<_EditItemSheet> {
  late final TextEditingController _name;
  late final TextEditingController _grams;
  late final TextEditingController _calories;
  late final TextEditingController _protein;
  late final TextEditingController _fat;
  late final TextEditingController _carbs;
  late final TextEditingController _sodium;
  late AiFoodItem _baseItem;
  bool _manualNutrition = false;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _baseItem = widget.item;
    _name = TextEditingController(text: widget.item.name);
    _grams = TextEditingController(
      text: formatEditableNumber(widget.item.grams),
    );
    _calories = TextEditingController(
      text: formatEditableNumber(widget.item.calories),
    );
    _protein = TextEditingController(
      text: formatEditableNumber(widget.item.proteinG),
    );
    _fat = TextEditingController(text: formatEditableNumber(widget.item.fatG));
    _carbs = TextEditingController(
      text: formatEditableNumber(widget.item.carbsG),
    );
    _sodium = TextEditingController(
      text: formatEditableNumber(widget.item.sodiumMg),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _grams.dispose();
    _calories.dispose();
    _protein.dispose();
    _fat.dispose();
    _carbs.dispose();
    _sodium.dispose();
    super.dispose();
  }

  double _scaleForGrams(double grams) {
    if (_baseItem.grams <= 0) return 1;
    final scale = grams / _baseItem.grams;
    return scale.isFinite && scale > 0 ? scale : 1;
  }

  void _recalculateFromPortion() {
    final grams = parseInputNumber(_grams.text);
    if (grams == null || grams <= 0 || grams > 3000) return;
    final scale = _scaleForGrams(grams);
    _calories.text = formatEditableNumber(_baseItem.calories * scale);
    _protein.text = formatEditableNumber(_baseItem.proteinG * scale);
    _fat.text = formatEditableNumber(_baseItem.fatG * scale);
    _carbs.text = formatEditableNumber(_baseItem.carbsG * scale);
    _sodium.text = formatEditableNumber(_baseItem.sodiumMg * scale);
  }

  void _onPortionChanged(String _) {
    setState(() {
      if (!_manualNutrition) _recalculateFromPortion();
    });
  }

  void _onNutritionChanged(String _) {
    setState(() => _manualNutrition = true);
  }

  void _resetNutrition() {
    setState(() {
      _manualNutrition = false;
      _recalculateFromPortion();
    });
  }

  Future<void> _reestimate() async {
    if (_loading) return;
    final name = _name.text.trim();
    final grams = double.tryParse(_grams.text.trim());
    if (name.isEmpty) {
      setState(() => _error = '先输入菜名');
      return;
    }
    if (grams == null || grams <= 0 || grams > 3000) {
      setState(() => _error = '份量请输入 1–3000g');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final config = await ref.read(aiConfigProvider.future);
      final result = await ref
          .read(foodLibraryServiceProvider)
          .lookupByName(name: name, grams: grams, config: config);
      if (!mounted) return;
      if (result == null) {
        setState(() {
          _loading = false;
          _error = '没有找到这道菜，请检查菜名或配置 AI。';
        });
        return;
      }
      final item = result.item;
      setState(() {
        _loading = false;
        _baseItem = item;
        _manualNutrition = false;
        _calories.text = formatEditableNumber(item.calories);
        _protein.text = formatEditableNumber(item.proteinG);
        _fat.text = formatEditableNumber(item.fatG);
        _carbs.text = formatEditableNumber(item.carbsG);
        _sodium.text = formatEditableNumber(item.sodiumMg);
      });
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '估算失败：$e';
      });
    }
  }

  void _submit() {
    final name = _name.text.trim();
    final grams = parseInputNumber(_grams.text);
    final calories = parseInputNumber(_calories.text);
    final protein = parseInputNumber(_protein.text);
    final fat = parseInputNumber(_fat.text);
    final carbs = parseInputNumber(_carbs.text);
    final sodium = parseInputNumber(_sodium.text);
    if (name.isEmpty || grams == null || grams <= 0 || grams > 3000) {
      setState(() => _error = '请填写名称和 1–3000g 的份量');
      return;
    }
    if (calories == null ||
        protein == null ||
        fat == null ||
        carbs == null ||
        sodium == null) {
      setState(() => _error = '营养值需要是正数，热量必须大于 0');
      return;
    }
    if (calories <= 0 || protein < 0 || fat < 0 || carbs < 0 || sodium < 0) {
      setState(() => _error = '营养值需要是正数，热量必须大于 0');
      return;
    }
    final scale = _scaleForGrams(grams);
    Navigator.pop(
      context,
      AiFoodItem(
        name: name,
        grams: grams,
        calories: calories,
        proteinG: protein,
        fatG: fat,
        carbsG: carbs,
        sodiumMg: sodium,
        confidence: widget.item.confidence,
        gramsMin: _baseItem.gramsMin == null
            ? null
            : _baseItem.gramsMin! * scale,
        gramsMax: _baseItem.gramsMax == null
            ? null
            : _baseItem.gramsMax! * scale,
        caloriesMin: _baseItem.caloriesMin == null
            ? null
            : _baseItem.caloriesMin! * scale,
        caloriesMax: _baseItem.caloriesMax == null
            ? null
            : _baseItem.caloriesMax! * scale,
        assumptions: widget.item.assumptions,
        category: widget.item.category,
        bbox: widget.item.bbox,
        photoPath: widget.item.photoPath,
        components: [
          for (final component in _baseItem.components)
            component.scaledTo(component.grams * scale),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('修改识别结果', style: t.text.section),
        SizedBox(height: t.space.xxxs),
        Text('识别错了可以改菜名、份量和营养；改完菜名可以重新估算。', style: t.text.caption),
        SizedBox(height: t.space.lg),
        TextField(
          controller: _name,
          autofocus: true,
          decoration: const InputDecoration(labelText: '食物名称'),
        ),
        SizedBox(height: t.space.md),
        TextField(
          controller: _grams,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: _onPortionChanged,
          decoration: const InputDecoration(labelText: '份量', suffixText: 'g'),
        ),
        SizedBox(height: t.space.md),
        Row(
          children: [
            Text('营养', style: t.text.captionStrong),
            const Spacer(),
            if (_manualNutrition)
              TextButton(
                onPressed: _loading ? null : _resetNutrition,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 30),
                  padding: EdgeInsets.symmetric(horizontal: t.space.xs),
                ),
                child: const Text('按份量重算'),
              ),
          ],
        ),
        SizedBox(height: t.space.xs),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _calories,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: _onNutritionChanged,
                decoration: const InputDecoration(
                  labelText: '热量',
                  suffixText: 'kcal',
                ),
              ),
            ),
            SizedBox(width: t.space.sm),
            Expanded(
              child: TextField(
                controller: _protein,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: _onNutritionChanged,
                decoration: const InputDecoration(
                  labelText: '蛋白',
                  suffixText: 'g',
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
                controller: _fat,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: _onNutritionChanged,
                decoration: const InputDecoration(
                  labelText: '脂肪',
                  suffixText: 'g',
                ),
              ),
            ),
            SizedBox(width: t.space.sm),
            Expanded(
              child: TextField(
                controller: _carbs,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: _onNutritionChanged,
                decoration: const InputDecoration(
                  labelText: '碳水',
                  suffixText: 'g',
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.md),
        TextField(
          controller: _sodium,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: _onNutritionChanged,
          decoration: const InputDecoration(labelText: '钠', suffixText: 'mg'),
        ),
        SizedBox(height: t.space.xs),
        Text(
          _manualNutrition
              ? '营养已手动调整；改份量不会覆盖，可点「按份量重算」恢复。'
              : '改份量会自动按比例重算营养，也可以直接改营养数值。',
          style: t.text.caption,
        ),
        if (_error != null) ...[
          SizedBox(height: t.space.sm),
          InlineNotice(
            message: _error!,
            icon: Icons.info_outline_rounded,
            color: t.warningStrong,
          ),
        ],
        SizedBox(height: t.space.md),
        PillButton(
          label: '按菜名重新估算',
          icon: Icons.auto_awesome_rounded,
          style: PillButtonStyle.secondary,
          expand: true,
          loading: _loading,
          onPressed: _loading ? null : _reestimate,
        ),
        SizedBox(height: t.space.lg),
        Row(
          children: [
            Expanded(
              child: PillButton(
                label: '取消',
                style: PillButtonStyle.secondary,
                height: AppMetrics.primaryButtonHeight,
                expand: true,
                onPressed: _loading ? null : () => Navigator.pop(context),
              ),
            ),
            SizedBox(width: t.space.md),
            Expanded(
              child: PillButton(
                label: '保存修改',
                style: PillButtonStyle.primary,
                height: AppMetrics.primaryButtonHeight,
                expand: true,
                onPressed: _loading ? null : _submit,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
