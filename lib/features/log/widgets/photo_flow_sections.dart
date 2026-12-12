part of '../photo_flow_screen.dart';

extension on _PhotoFlowScreenState {
  Widget _buildBody() {
    final t = context.tokens;
    if (_loading) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(t.space.page),
          child: SizedBox(
            width: double.infinity,
            child: AppCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 32,
                    height: 32,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: t.accentStrong,
                    ),
                  ),
                  SizedBox(height: t.space.lg),
                  Text('正在识别食物…', style: t.text.section),
                  SizedBox(height: t.space.xs),
                  Text(
                    '通常需要 3–8 秒，请保持网络畅通。',
                    textAlign: TextAlign.center,
                    style: t.text.caption,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(t.space.page),
          child: SizedBox(
            width: double.infinity,
            child: AppCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: t.warningSoft,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.cloud_off_rounded,
                      size: 26,
                      color: t.warningStrong,
                    ),
                  ),
                  SizedBox(height: t.space.md),
                  Text('识别没有完成', style: t.text.section),
                  SizedBox(height: t.space.xs),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: t.text.body.copyWith(color: t.textSecondary),
                  ),
                  SizedBox(height: t.space.lg),
                  if (_imagePath != null)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _analyze,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('重试'),
                      ),
                    ),
                  SizedBox(height: t.space.xs),
                  TextButton(
                    onPressed: () {
                      final day = Uri.encodeComponent(
                        widget.day.toIso8601String(),
                      );
                      context.push('/add-food?meal=$_meal&day=$day');
                    },
                    child: const Text('先手动添加'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (_result == null) {
      return _buildPicker();
    }
    return _buildResult();
  }

  Widget _buildPicker() {
    final t = context.tokens;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        t.space.page,
        t.space.md,
        t.space.page,
        t.space.xxl,
      ),
      children: [
        AppCard(
          padding: EdgeInsets.fromLTRB(
            t.space.lg,
            t.space.xxl,
            t.space.lg,
            t.space.lg,
          ),
          child: Column(
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: t.accentSoft,
                ),
                child: Icon(
                  Icons.camera_alt_rounded,
                  size: 32,
                  color: t.accentStrong,
                ),
              ),
              SizedBox(height: t.space.lg),
              Text(
                '拍一张，或者从相册选一张',
                textAlign: TextAlign.center,
                style: t.text.section,
              ),
              SizedBox(height: t.space.xs),
              Text(
                '尽量俯拍、光线充足，把整盘食物放进画面。酱汁和油会影响估算，保存前可以改份量。',
                textAlign: TextAlign.center,
                style: t.text.body.copyWith(color: t.textSecondary),
              ),
              SizedBox(height: t.space.lg),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _pick(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt_rounded, size: 19),
                      label: const Text('拍照'),
                    ),
                  ),
                  SizedBox(width: t.space.md),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pick(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_rounded, size: 18),
                      label: const Text('相册'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.xs),
        Center(
          child: TextButton.icon(
            onPressed: _demo,
            style: TextButton.styleFrom(foregroundColor: t.warningStrong),
            icon: const Icon(Icons.science_rounded, size: 18),
            label: const Text('先用演示识别看看'),
          ),
        ),
        SizedBox(height: t.space.sm),
        AppCard(
          padding: EdgeInsets.all(t.space.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 18,
                color: t.textSecondary,
              ),
              SizedBox(width: t.space.sm),
              Expanded(
                child: Text(
                  '没有配置 API Key 时，识别会返回固定的演示结果。到「我的 → AI 识别」里配置后即可识别真实照片。',
                  style: t.text.caption,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildResult() {
    final t = context.tokens;
    final result = _result!;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              t.space.page,
              t.space.md,
              t.space.page,
              t.space.md,
            ),
            children: [
              if (_imagePath != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(t.radii.card),
                  child: Image.file(
                    File(_imagePath!),
                    height: 176,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      height: 120,
                      alignment: Alignment.center,
                      color: t.cardMuted,
                      child: Text('图片预览不可用', style: t.text.caption),
                    ),
                  ),
                ),
                SizedBox(height: t.space.md),
              ],
              if (result.mock) ...[
                Container(
                  padding: EdgeInsets.all(t.space.md),
                  decoration: BoxDecoration(
                    color: t.warningSoft,
                    borderRadius: BorderRadius.circular(t.radii.small),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.science_rounded,
                        size: 18,
                        color: t.warningStrong,
                      ),
                      SizedBox(width: t.space.sm),
                      Expanded(
                        child: Text(
                          '这是演示结果。配置 API Key 后可识别真实照片。',
                          style: t.text.caption.copyWith(
                            color: t.warningStrong,
                            height: 1.45,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => context.push('/settings/ai'),
                        style: TextButton.styleFrom(
                          foregroundColor: t.warningStrong,
                          minimumSize: const Size(0, 32),
                          padding: EdgeInsets.symmetric(horizontal: t.space.xs),
                        ),
                        child: const Text('去配置'),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: t.space.md),
              ],
              if (result.note != null && result.note!.isNotEmpty) ...[
                Text(result.note!, style: t.text.caption),
                SizedBox(height: t.space.sm),
              ],
              for (var i = 0; i < _items.length; i++) ...[
                _AiItemCard(
                  item: _items[i],
                  onEditGrams: () => _editGrams(i),
                  onRemove: () => rebuild(() => _items.removeAt(i)),
                ),
                SizedBox(height: t.space.sm),
              ],
              SizedBox(height: t.space.xxs),
              OutlinedButton.icon(
                onPressed: _addManualItem,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('补充一项'),
              ),
              SizedBox(height: t.space.md),
              AppCard(
                child: Column(
                  children: [
                    Row(
                      children: [
                        Text('这一餐合计', style: t.text.cardTitle),
                        const Spacer(),
                        Text(
                          '${_totalCalories.round()} kcal',
                          style: t.text.numberLarge.copyWith(
                            color: t.accentStrong,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: t.space.md),
                    Row(
                      children: [
                        Expanded(
                          child: StatColumn(
                            label: '蛋白',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.proteinG).round()}',
                            unit: 'g',
                            color: t.protein,
                          ),
                        ),
                        Expanded(
                          child: StatColumn(
                            label: '脂肪',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.fatG).round()}',
                            unit: 'g',
                            color: t.fat,
                          ),
                        ),
                        Expanded(
                          child: StatColumn(
                            label: '碳水',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.carbsG).round()}',
                            unit: 'g',
                            color: t.carbs,
                          ),
                        ),
                        Expanded(
                          child: StatColumn(
                            label: '钠',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.sodiumMg).round()}',
                            unit: 'mg',
                            color: t.sodium,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              SizedBox(height: t.space.md),
              Text('记到哪一餐', style: t.text.cardTitle),
              SizedBox(height: t.space.sm),
              Wrap(
                spacing: t.space.sm,
                runSpacing: t.space.sm,
                children: [
                  for (final meal in const [
                    'breakfast',
                    'lunch',
                    'dinner',
                    'snack',
                  ])
                    GlassPill(
                      label: mealTypeLabel(meal),
                      selected: _meal == meal,
                      onTap: () => rebuild(() => _meal = meal),
                    ),
                ],
              ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          minimum: EdgeInsets.fromLTRB(
            t.space.page,
            t.space.sm,
            t.space.page,
            t.space.md,
          ),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _saving || _items.isEmpty ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded, size: 19),
              label: Text(
                _saving
                    ? '保存中…'
                    : '保存到${mealTypeLabel(_meal)} · ${_totalCalories.round()} kcal',
              ),
            ),
          ),
        ),
      ],
    );
  }
}
