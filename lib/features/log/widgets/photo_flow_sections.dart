part of '../photo_flow_screen.dart';

extension on _PhotoFlowScreenState {
  /// True when photo recognition will initially run on the local model: either
  /// the user selected local mode, or cloud mode cannot reach a cloud config
  /// and a local model is ready.
  bool get _useLocalVision {
    final config = ref.watch(aiConfigProvider).value;
    final local = ref.watch(localModelProvider);
    if (config != null && !config.enabled) return false;
    if (!local.isReady) return false;
    if (config == null) return true;
    if (config.engine == AiEngine.local) return true;
    return !config.isChatReady;
  }

  /// True when cloud mode may fall back to a vision-capable local model after
  /// a cloud failure. Used to keep the loading hint honest while cloud runs.
  bool get _mayFallbackLocal {
    final config = ref.watch(aiConfigProvider).value;
    final local = ref.watch(localModelProvider);
    if (config == null || !config.enabled) return false;
    if (config.engine != AiEngine.cloud || !config.isChatReady) return false;
    return local.isReady && local.selectedTier.supportsVision;
  }

  bool get _textOnlyLocalSelected {
    final local = ref.watch(localModelProvider);
    if (!local.isReady || local.selectedTier.supportsVision) {
      return false;
    }
    return _useLocalVision;
  }

  /// True when local mode is selected but no downloaded tier is ready.
  bool get _localSelectedNotReady {
    final config = ref.watch(aiConfigProvider).value;
    final local = ref.watch(localModelProvider);
    if (config == null || !config.enabled) return false;
    return config.engine == AiEngine.local && !local.isReady;
  }

  List<Widget> _buildBody() {
    if (_loading) return _buildLoading();
    if (_error != null) return _buildError();
    if (_result == null) return _buildPicker();
    return _buildResult();
  }

  List<Widget> _buildLoading() {
    final t = context.tokens;
    final local = _useLocalVision;
    final mayFallback = _mayFallbackLocal;
    return [
      SizedBox(height: t.space.xxl),
      BentoCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            RecognitionProgressView(
              progress: _progress,
              isPhoto: true,
              isLocal: local,
            ),
            SizedBox(height: t.space.md),
            Text(
              local
                  ? '首次识别需要载入模型，可能要 10–30 秒；全程离线，不会上传照片。'
                  : mayFallback
                  ? '若云端请求失败，会自动切换到本地模型；切换后生成过程与 token 进度会实时显示。'
                  : '通常需要 3–8 秒，请保持网络畅通。',
              style: t.text.caption,
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildError() {
    final t = context.tokens;
    return [
      SizedBox(height: t.space.lg),
      BentoCard(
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
            if (_imagePath != null) ...[
              PillButton(
                label: '重试',
                icon: Icons.refresh_rounded,
                style: PillButtonStyle.primary,
                expand: true,
                onPressed: _analyze,
              ),
              SizedBox(height: t.space.sm),
            ],
            PillButton(
              label: '先手动添加',
              style: PillButtonStyle.secondary,
              expand: true,
              onPressed: () {
                final day = Uri.encodeComponent(widget.day.toIso8601String());
                context.push('/add-food?meal=$_meal&day=$day');
              },
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildPicker() {
    final t = context.tokens;
    final local = _useLocalVision;
    final textOnlyLocal = _textOnlyLocalSelected;
    final localSelectedNotReady = _localSelectedNotReady;
    final config = ref.watch(aiConfigProvider).value;
    final aiDisabled = config != null && !config.enabled;
    final configReady = config?.isChatReady ?? false;
    final localState = ref.watch(localModelProvider);
    final textOnlyTierInstalled =
        localState.isReady && !localState.selectedTier.supportsVision;
    final textOnlyLabel = localState.selectedTier.label;
    final visionFallback =
        localState.isReady && localState.selectedTier.supportsVision;
    return [
      BentoCard(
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
              '尽量俯拍、光线充足，把整盘食物放进画面。酱汁和油会影响估算，保存前可以改菜名、份量和营养。',
              textAlign: TextAlign.center,
              style: t.text.body.copyWith(color: t.textSecondary),
            ),
            SizedBox(height: t.space.lg),
            Row(
              children: [
                Expanded(
                  child: _SourceTile(
                    icon: Icons.camera_alt_rounded,
                    label: '拍照',
                    selected: true,
                    onTap: () => _pick(ImageSource.camera),
                  ),
                ),
                SizedBox(width: t.space.md),
                Expanded(
                  child: _SourceTile(
                    icon: Icons.photo_library_rounded,
                    label: '相册',
                    selected: false,
                    onTap: () => _pick(ImageSource.gallery),
                  ),
                ),
              ],
            ),
            SizedBox(height: t.space.md),
            PillButton(
              label: '先用演示识别看看',
              icon: Icons.science_rounded,
              style: PillButtonStyle.secondary,
              expand: true,
              onPressed: _demo,
            ),
          ],
        ),
      ),
      SizedBox(height: t.space.md),
      BentoCard(
        color: t.cardMuted,
        padding: EdgeInsets.all(t.space.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline_rounded, size: 18, color: t.textSecondary),
            SizedBox(width: t.space.sm),
            Expanded(
              child: Text(
                aiDisabled
                    ? 'AI 功能已在「我的 → AI 功能」关闭；拍照识别暂不可用，可先手动添加，或到设置中重新启用 AI 功能。'
                    : textOnlyLocal
                    ? (localState.selectedTier == LocalModelTier.lite
                          ? (config?.engine == AiEngine.local
                                ? '当前使用 0.8B 极速档，只支持文字单品记录，不支持拍照识别；请到「我的 → AI 功能 → 本地模型」切换到 2B 主力档，或到「AI 功能」切换为云端 API。'
                                : '本地已下载 0.8B 极速档，仅支持文字单品记录，不支持拍照识别；请在「我的 → AI 功能」完善云端配置，或到「本地模型」切换到 2B 主力档。')
                          : (config?.engine == AiEngine.local
                                ? '当前使用 $textOnlyLabel，支持文字多轮记录但不支持拍照识别；请到「我的 → AI 功能 → 本地模型」切换到 2B 主力档，或到「AI 功能」切换为云端 API。'
                                : '本地已下载 $textOnlyLabel，不支持拍照识别；请在「我的 → AI 功能」完善云端配置，或到「本地模型」切换到 2B 主力档。'))
                    : localSelectedNotReady
                    ? (!localState.supported
                          ? '已选择本地模型，但当前设备不支持本地模型推理；请到「我的 → AI 功能」切回云端 API。'
                          : '已选择本地模型，但模型尚未下载或未就绪；请到「我的 → AI 功能 → 本地模型」下载 2B 主力档，或到「AI 功能」切回云端 API。')
                    : local
                    ? '当前使用本地模型离线识别，照片不会上传；首次识别需要几秒载入模型。'
                    : configReady
                    ? visionFallback
                          ? '当前使用云端 API 识别；请求失败时会自动切换到已下载的 2B 主力档。'
                          : textOnlyTierInstalled
                          ? (localState.selectedTier == LocalModelTier.lite
                                ? '当前使用云端 API 识别；本地 0.8B 极速档不支持拍照，云端请求失败时无法回退。'
                                : '当前使用云端 API 识别；本地「$textOnlyLabel」不支持拍照，云端请求失败时无法回退。')
                          : '当前使用云端 API 识别。'
                    : '没有配置 API Key 时，识别会返回固定的演示结果。到「我的 → AI 功能」配置 API Key 或切换为本地模型后即可识别真实照片。',
                style: t.text.body.copyWith(color: t.textSecondary),
              ),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildResult() {
    final t = context.tokens;
    final result = _result!;
    return [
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
        BentoCard(
          color: t.warningSoft,
          padding: EdgeInsets.all(t.space.md),
          child: Row(
            children: [
              Icon(Icons.science_rounded, size: 18, color: t.warningStrong),
              SizedBox(width: t.space.sm),
              Expanded(
                child: Text(
                  '这是演示结果。配置 API Key 或下载本地模型后可识别真实照片。',
                  style: t.text.caption.copyWith(
                    color: t.warningStrong,
                    height: 1.45,
                  ),
                ),
              ),
              SizedBox(width: t.space.xs),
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
      if (result.local) ...[
        BentoCard(
          color: t.accentSoft,
          padding: EdgeInsets.all(t.space.md),
          child: Row(
            children: [
              Icon(Icons.offline_bolt_rounded, size: 18, color: t.accentStrong),
              SizedBox(width: t.space.sm),
              Expanded(
                child: Text(
                  result.fallbackFromCloud
                      ? '云端 API 不可用或未配置，已自动切换到本地模型离线识别；营养为估算值，保存前可以调整。'
                      : '本地模型离线识别：照片没有上传，营养为估算值，保存前可以调整。',
                  style: t.text.caption.copyWith(
                    color: t.accentStrong,
                    height: 1.45,
                  ),
                ),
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
          key: ObjectKey(_items[i]),
          item: _items[i],
          onEdit: () => _editItem(i),
          onEditGrams: () => _editGrams(i),
          onRemove: () => _removeItem(i),
          onSplit: () => _splitItem(i),
          unmatchedPanel: _strictActive && !_items[i].fromLibrary
              ? LibraryMatchPanel(
                  candidates: i < _candidates.length
                      ? _candidates[i]
                      : const [],
                  logOnly: _items[i].logOnly,
                  onlineBusy: _onlineBusy,
                  onBindFood: (food) => _bindCandidateFood(i, food),
                  onSearchLibrary: () => _searchLibraryForItem(i),
                  onSearchOnline: () => _searchOnlineForItem(i),
                  onLogOnly: () => rebuild(
                    () => _items[i] = _items[i].copyWith(logOnly: true),
                  ),
                )
              : null,
        ),
        SizedBox(height: t.space.sm),
      ],
      SizedBox(height: t.space.xxs),
      PillButton(
        label: '补充一项',
        icon: Icons.add_rounded,
        style: PillButtonStyle.secondary,
        expand: true,
        onPressed: _addManualItem,
      ),
      SizedBox(height: t.space.lg),
      BentoCard(
        child: Column(
          children: [
            Row(
              children: [
                Expanded(child: Text('这一餐合计', style: t.text.cardTitle)),
                SizedBox(width: t.space.sm),
                Text(
                  '${formatNutrient(_totalCalories)} kcal',
                  style: t.text.numberLarge.copyWith(color: t.accentStrong),
                ),
              ],
            ),
            SizedBox(height: t.space.md),
            Row(
              children: [
                Expanded(
                  child: StatColumn(
                    label: '蛋白',
                    value: formatNutrient(
                      _items.fold<double>(0, (s, e) => s + e.proteinG),
                    ),
                    unit: 'g',
                    color: t.protein,
                  ),
                ),
                Expanded(
                  child: StatColumn(
                    label: '脂肪',
                    value: formatNutrient(
                      _items.fold<double>(0, (s, e) => s + e.fatG),
                    ),
                    unit: 'g',
                    color: t.fat,
                  ),
                ),
                Expanded(
                  child: StatColumn(
                    label: '碳水',
                    value: formatNutrient(
                      _items.fold<double>(0, (s, e) => s + e.carbsG),
                    ),
                    unit: 'g',
                    color: t.carbs,
                  ),
                ),
                Expanded(
                  child: StatColumn(
                    label: '钠',
                    value: formatNutrient(
                      _items.fold<double>(0, (s, e) => s + e.sodiumMg),
                    ),
                    unit: 'mg',
                    color: t.sodium,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      SizedBox(height: t.space.lg),
      const AppSectionTitle(title: '记到哪一餐'),
      Wrap(
        spacing: t.space.sm,
        runSpacing: t.space.sm,
        children: [
          for (final meal in const ['breakfast', 'lunch', 'dinner', 'snack'])
            GlassPill(
              label: mealTypeLabel(meal),
              selected: _meal == meal,
              onTap: () => rebuild(() => _meal = meal),
            ),
        ],
      ),
    ];
  }

  Widget _buildBottomBar() {
    return PillButton(
      label: _saving
          ? '保存中…'
          : '保存到${mealTypeLabel(_meal)} · '
                '${formatNutrient(_totalCalories)} kcal',
      icon: _saving ? null : Icons.check_rounded,
      style: PillButtonStyle.primary,
      expand: true,
      loading: _saving,
      onPressed: _saving || _items.isEmpty ? null : _save,
    );
  }
}
