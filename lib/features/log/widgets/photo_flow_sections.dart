part of '../photo_flow_screen.dart';

extension on _PhotoFlowScreenState {
  Widget _buildBody() {
    if (_loading) {
      return Center(
        child: GlassCard(
          radius: AppRadii.r26,
          padding: const EdgeInsets.all(AppSpacing.s26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 34,
                height: 34,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: AppColors.mint,
                ),
              ),
              const SizedBox(height: AppSpacing.s16),
              const Text(
                '正在识别食物…',
                style: TextStyle(
                  fontSize: AppFontSizes.s16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.s6),
              Text(
                '通常需要 3–8 秒，请保持网络畅通。',
                style: TextStyle(
                  fontSize: AppFontSizes.s11,
                  color: AppColors.muted.withValues(alpha: 0.9),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.s20),
          child: GlassCard(
            radius: AppRadii.r26,
            padding: const EdgeInsets.all(AppSpacing.s22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.cloud_off_rounded,
                  size: 38,
                  color: AppColors.orange,
                ),
                const SizedBox(height: AppSpacing.s12),
                const Text(
                  '识别没有完成',
                  style: TextStyle(
                    fontSize: AppFontSizes.s17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.s7),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: AppFontSizes.s11_5,
                    color: AppColors.muted,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: AppSpacing.s16),
                if (_imagePath != null)
                  FilledButton.icon(
                    onPressed: _analyze,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('重试'),
                  ),
                const SizedBox(height: AppSpacing.s8),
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
      );
    }
    if (_result == null) {
      return _buildPicker();
    }
    return _buildResult();
  }

  Widget _buildPicker() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s20,
        AppSpacing.s8,
        AppSpacing.s20,
        AppSpacing.s24,
      ),
      children: [
        GlassCard(
          radius: AppRadii.r28,
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.s22,
            AppSpacing.s28,
            AppSpacing.s22,
            AppSpacing.s24,
          ),
          child: Column(
            children: [
              Container(
                width: 74,
                height: 74,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.mint.withValues(alpha: 0.10),
                  border: Border.all(
                    color: AppColors.mint.withValues(alpha: 0.22),
                  ),
                ),
                child: const Icon(
                  Icons.camera_alt_rounded,
                  size: 32,
                  color: AppColors.mint,
                ),
              ),
              const SizedBox(height: AppSpacing.s18),
              const Text(
                '拍一张，或者从相册选一张',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppFontSizes.s18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: AppSpacing.s7),
              const Text(
                '尽量俯拍、光线充足，把整盘食物放进画面。酱汁和油会影响估算，保存前可以改份量。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppFontSizes.s11_5,
                  color: AppColors.muted,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: AppSpacing.s20),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _pick(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt_rounded, size: 19),
                      label: const Text('拍照'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.s10),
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
        const SizedBox(height: AppSpacing.s14),
        TextButton.icon(
          onPressed: _demo,
          style: TextButton.styleFrom(foregroundColor: AppColors.orange),
          icon: const Icon(Icons.science_rounded, size: 18),
          label: const Text('先用演示识别看看'),
        ),
        const SizedBox(height: AppSpacing.s18),
        const GlassCard(
          radius: AppRadii.r20,
          padding: EdgeInsets.all(AppSpacing.s16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 17,
                color: AppColors.muted,
              ),
              SizedBox(width: AppSpacing.s10),
              Expanded(
                child: Text(
                  '没有配置 API Key 时，识别会返回固定的演示结果。到「我的 → AI 识别」里配置后即可识别真实照片。',
                  style: TextStyle(
                    fontSize: AppFontSizes.s10_5,
                    color: AppColors.muted,
                    height: 1.55,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildResult() {
    final result = _result!;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.s20,
              AppSpacing.s8,
              AppSpacing.s20,
              AppSpacing.s12,
            ),
            children: [
              if (_imagePath != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.r22),
                  child: Image.file(
                    File(_imagePath!),
                    height: 176,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      height: 120,
                      alignment: Alignment.center,
                      color: Colors.white.withValues(alpha: 0.04),
                      child: const Text(
                        '图片预览不可用',
                        style: TextStyle(
                          fontSize: AppFontSizes.s11,
                          color: AppColors.muted,
                        ),
                      ),
                    ),
                  ),
                ),
              if (_imagePath != null) const SizedBox(height: AppSpacing.s12),
              if (result.mock)
                Container(
                  margin: const EdgeInsets.only(bottom: AppSpacing.s12),
                  padding: const EdgeInsets.all(AppSpacing.s13),
                  decoration: BoxDecoration(
                    color: AppColors.orange.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(AppRadii.r16),
                    border: Border.all(
                      color: AppColors.orange.withValues(alpha: 0.24),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.science_rounded,
                        size: 18,
                        color: AppColors.orange,
                      ),
                      const SizedBox(width: AppSpacing.s9),
                      const Expanded(
                        child: Text(
                          '这是演示结果。配置 API Key 后可识别真实照片。',
                          style: TextStyle(
                            fontSize: AppFontSizes.s11,
                            color: AppColors.orange,
                            height: 1.45,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => context.push('/settings/ai'),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.orange,
                          minimumSize: const Size(0, 30),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.s6,
                          ),
                        ),
                        child: const Text('去配置'),
                      ),
                    ],
                  ),
                ),
              if (result.note != null && result.note!.isNotEmpty) ...[
                Text(
                  result.note!,
                  style: const TextStyle(
                    fontSize: AppFontSizes.s11,
                    color: AppColors.muted,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: AppSpacing.s10),
              ],
              for (var i = 0; i < _items.length; i++) ...[
                _AiItemCard(
                  item: _items[i],
                  onEditGrams: () => _editGrams(i),
                  onRemove: () => rebuild(() => _items.removeAt(i)),
                ),
                const SizedBox(height: AppSpacing.s9),
              ],
              OutlinedButton.icon(
                onPressed: _addManualItem,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('补充一项'),
              ),
              const SizedBox(height: AppSpacing.s14),
              GlassCard(
                radius: AppRadii.r22,
                padding: const EdgeInsets.all(AppSpacing.s16),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Text(
                          '这一餐合计',
                          style: TextStyle(
                            fontSize: AppFontSizes.s13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${_totalCalories.round()} kcal',
                          style: const TextStyle(
                            fontSize: AppFontSizes.s18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.mint,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.s12),
                    Row(
                      children: [
                        Expanded(
                          child: StatColumn(
                            label: '蛋白',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.proteinG).round()}',
                            unit: 'g',
                          ),
                        ),
                        Expanded(
                          child: StatColumn(
                            label: '脂肪',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.fatG).round()}',
                            unit: 'g',
                          ),
                        ),
                        Expanded(
                          child: StatColumn(
                            label: '碳水',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.carbsG).round()}',
                            unit: 'g',
                          ),
                        ),
                        Expanded(
                          child: StatColumn(
                            label: '钠',
                            value:
                                '${_items.fold<double>(0, (s, e) => s + e.sodiumMg).round()}',
                            unit: 'mg',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.s14),
              const Text(
                '记到哪一餐',
                style: TextStyle(
                  fontSize: AppFontSizes.s13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.s8),
              Wrap(
                spacing: AppSpacing.s8,
                runSpacing: 8,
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
          minimum: const EdgeInsets.fromLTRB(
            AppSpacing.s20,
            AppSpacing.s4,
            AppSpacing.s20,
            AppSpacing.s12,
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
