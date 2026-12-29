part of '../describe_log_screen.dart';

const _describeMeals = ['breakfast', 'lunch', 'dinner', 'snack'];

const _describeExamples = [
  '中午吃了两碗米饭、番茄炒蛋和半杯可乐',
  '早餐两个鸡蛋一杯无糖豆浆',
  '下午加餐一个苹果，晚饭鸡胸肉沙拉',
];

const _liteExamples = ['一碗米饭', '两个鸡蛋', '一个苹果'];

extension on _DescribeLogScreenState {
  /// Whether the next request will initially run on the 0.8B lite tier.
  /// After a local result this also reflects the tier that actually served it,
  /// including a cloud-failure fallback.
  bool get _useLocalSelected {
    final config = ref.watch(aiConfigProvider).value;
    return config?.engine == AiEngine.local;
  }

  bool get _useLiteLocal {
    final config = ref.watch(aiConfigProvider).value;
    final local = ref.watch(localModelProvider);
    if (config != null && !config.enabled) return false;
    if (!local.isReady || local.selectedTier != LocalModelTier.lite) {
      return false;
    }
    if (_local) return true;
    return config == null ||
        config.engine == AiEngine.local ||
        !config.isChatReady;
  }

  List<Widget> _buildBody() {
    final t = context.tokens;
    final lite = _useLiteLocal;
    final config = ref.watch(aiConfigProvider).value;
    final localState = ref.watch(localModelProvider);
    final aiDisabled = config != null && !config.enabled;
    final localNotReady =
        !aiDisabled && config?.engine == AiEngine.local && !localState.isReady;
    return [
      if (aiDisabled) ...[
        InlineNotice(
          message: 'AI 功能已在「我的 → AI 功能」关闭；一句话记录暂不可用，可先手动添加，或到设置中重新启用 AI 功能。',
          action: TextButton(
            onPressed: () => context.push('/settings/ai'),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: EdgeInsets.symmetric(horizontal: t.space.xs),
            ),
            child: const Text('去设置'),
          ),
        ),
        SizedBox(height: t.space.md),
      ],
      if (localNotReady) ...[
        InlineNotice(
          message: !localState.supported
              ? '已选择本地模型，但当前设备不支持本地模型推理；请切换到云端 API。'
              : '已选择本地模型，但模型尚未就绪；请下载本地模型，或切换到云端 API。',
          icon: Icons.warning_amber_rounded,
          color: t.warningStrong,
          action: TextButton(
            onPressed: () => context.push('/settings/ai'),
            style: TextButton.styleFrom(
              foregroundColor: t.warningStrong,
              minimumSize: const Size(0, 32),
              padding: EdgeInsets.symmetric(horizontal: t.space.xs),
            ),
            child: const Text('去设置'),
          ),
        ),
        SizedBox(height: t.space.md),
      ],
      if (_mock) ...[
        _MockNotice(onConfigure: () => context.push('/settings/ai')),
        SizedBox(height: t.space.md),
      ],
      if (_local) ...[
        _LocalNotice(
          lite: lite,
          fallback: _fallback,
          onConfigure: () => context.push('/settings/ai/local'),
        ),
        SizedBox(height: t.space.md),
      ],
      if (_turns.isEmpty) ...[
        _IntroCard(
          examples: lite ? _liteExamples : _describeExamples,
          lite: lite,
          onPick: _fillExample,
        ),
        SizedBox(height: t.space.lg),
      ],
      for (final turn in _turns) ...[
        _UserBubble(text: turn.userText),
        SizedBox(height: t.space.sm),
        _AssistantBubble(
          turn: turn,
          isLocal: _useLocalSelected || _useLiteLocal,
          onRetry: () => _retry(turn),
          onManual: _openManual,
        ),
        SizedBox(height: t.space.md),
      ],
      if (_items.isNotEmpty) ...[
        const AppSectionTitle(title: '本次待记录', subtitle: '保存前可以改份量、名称或移除'),
        for (var i = 0; i < _items.length; i++) ...[
          _DraftItemCard(
            key: ObjectKey(_items[i]),
            item: _items[i],
            onEdit: () => _editItem(i),
            onEditGrams: () => _editGrams(i),
            onRemove: () => _removeItem(i),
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
        _TotalCard(items: _items),
        SizedBox(height: t.space.lg),
        const AppSectionTitle(title: '记到哪一餐'),
        Wrap(
          spacing: t.space.sm,
          runSpacing: t.space.sm,
          children: [
            for (final meal in _describeMeals)
              GlassPill(
                label: mealTypeLabel(meal),
                selected: _meal == meal,
                onTap: () => rebuild(() => _meal = meal),
              ),
          ],
        ),
        SizedBox(height: t.space.lg),
      ],
    ];
  }

  Widget _buildBottomBar() {
    final t = context.tokens;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_items.isNotEmpty) ...[
          PillButton(
            label: _saving
                ? '保存中…'
                : '保存到${mealTypeLabel(_meal)} · '
                      '${formatNutrient(_totalCalories)} kcal',
            icon: _saving ? null : Icons.check_rounded,
            style: PillButtonStyle.primary,
            expand: true,
            loading: _saving,
            onPressed: _saving || _loading ? null : _save,
          ),
          SizedBox(height: t.space.sm),
        ],
        _Composer(
          controller: _input,
          focusNode: _focus,
          enabled: !_saving,
          loading: _loading,
          canSend: _canSend,
          hintText: _items.isEmpty
              ? (_useLiteLocal ? '输入一个食物，比如：一碗米饭' : '比如：中午吃了两碗米饭和番茄炒蛋')
              : (_useLiteLocal ? '极速档不支持多轮修改，可点「重来」再记一个' : '继续补充或修改，比如：米饭改成半碗'),
          onChanged: (_) => rebuild(() {}),
          onSend: _send,
        ),
      ],
    );
  }
}

class _MockNotice extends StatelessWidget {
  const _MockNotice({required this.onConfigure});

  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return BentoCard(
      color: t.warningSoft,
      padding: EdgeInsets.all(t.space.md),
      child: Row(
        children: [
          Icon(Icons.science_rounded, size: 18, color: t.warningStrong),
          SizedBox(width: t.space.sm),
          Expanded(
            child: Text(
              '这是演示解析。配置 API Key 后可解析你的真实描述。',
              style: t.text.caption.copyWith(
                color: t.warningStrong,
                height: 1.45,
              ),
            ),
          ),
          SizedBox(width: t.space.xs),
          TextButton(
            onPressed: onConfigure,
            style: TextButton.styleFrom(
              foregroundColor: t.warningStrong,
              minimumSize: const Size(0, 32),
              padding: EdgeInsets.symmetric(horizontal: t.space.xs),
            ),
            child: const Text('去配置'),
          ),
        ],
      ),
    );
  }
}

class _LocalNotice extends StatelessWidget {
  const _LocalNotice({
    required this.lite,
    required this.fallback,
    required this.onConfigure,
  });

  final bool lite;
  final bool fallback;
  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final message = fallback
        ? lite
              ? '云端 API 不可用或未配置，已自动切换到本地 0.8B 极速档：一次只识别一个食物，不支持多轮修改。'
              : '云端 API 不可用或未配置，已自动切换到本地模型离线识别；本次结果由本机计算。'
        : lite
        ? '正在使用本地 0.8B 极速档离线识别：一次只识别一个食物，不支持多轮修改。'
        : '正在使用本地模型离线识别，图片和文字不会上传。';
    return BentoCard(
      color: t.accentSoft,
      padding: EdgeInsets.all(t.space.md),
      child: Row(
        children: [
          Icon(Icons.offline_bolt_rounded, size: 18, color: t.accentStrong),
          SizedBox(width: t.space.sm),
          Expanded(
            child: Text(
              message,
              style: t.text.caption.copyWith(
                color: t.accentStrong,
                height: 1.45,
              ),
            ),
          ),
          SizedBox(width: t.space.xs),
          TextButton(
            onPressed: onConfigure,
            style: TextButton.styleFrom(
              foregroundColor: t.accentStrong,
              minimumSize: const Size(0, 32),
              padding: EdgeInsets.symmetric(horizontal: t.space.xs),
            ),
            child: const Text('模型'),
          ),
        ],
      ),
    );
  }
}

class _IntroCard extends StatelessWidget {
  const _IntroCard({
    required this.examples,
    required this.onPick,
    this.lite = false,
  });

  final List<String> examples;
  final ValueChanged<String> onPick;
  final bool lite;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: t.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 22,
                  color: t.accentStrong,
                ),
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('像聊天一样记录', style: t.text.cardTitle),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      lite
                          ? '当前是 0.8B 极速档，只识别简短的单个食物描述；本地食物库能查到的优先用食物库，确认后记入。需要一次记录多项或修改，可到 AI 功能里切换到 2B 主力档。'
                          : '说说吃了什么，AI 拆成食物、份量和营养；本地食物库能查到的优先用食物库，确认后记入。还可以接着说「再加一个苹果」或「米饭改成半碗」。',
                      style: t.text.body.copyWith(
                        color: t.textSecondary,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.md),
          Divider(height: 1, color: t.divider),
          SizedBox(height: t.space.xs),
          Text('试试这样说', style: t.text.captionStrong),
          for (final example in examples)
            PressableScale(
              onTap: () => onPick(example),
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: t.space.xs),
                child: Row(
                  children: [
                    Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 16,
                      color: t.textTertiary,
                    ),
                    SizedBox(width: t.space.sm),
                    Expanded(
                      child: Text(
                        example,
                        style: t.text.body.copyWith(color: t.textSecondary),
                      ),
                    ),
                    SizedBox(width: t.space.xs),
                    Icon(
                      Icons.north_west_rounded,
                      size: 15,
                      color: t.textTertiary,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.82,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: t.space.md,
          vertical: t.space.sm + t.space.xxxs,
        ),
        decoration: BoxDecoration(
          color: t.accentSoft,
          borderRadius: BorderRadius.circular(t.radii.card),
        ),
        child: Text(
          text,
          style: t.text.body.copyWith(color: t.accentStrong, height: 1.4),
        ),
      ),
    );
  }
}

class _AssistantBubble extends StatelessWidget {
  const _AssistantBubble({
    required this.turn,
    required this.isLocal,
    required this.onRetry,
    required this.onManual,
  });

  final _Turn turn;
  final bool isLocal;
  final VoidCallback onRetry;
  final VoidCallback onManual;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final error = turn.error;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: error != null ? t.warningSoft : t.accentSoft,
            shape: BoxShape.circle,
          ),
          child: Icon(
            error != null
                ? Icons.error_outline_rounded
                : Icons.auto_awesome_rounded,
            size: 15,
            color: error != null ? t.warningStrong : t.accentStrong,
          ),
        ),
        SizedBox(width: t.space.sm),
        Expanded(
          child: Container(
            padding: EdgeInsets.all(t.space.md),
            decoration: BoxDecoration(
              color: error != null ? t.warningSoft : t.cardMuted,
              borderRadius: BorderRadius.circular(t.radii.card),
            ),
            child: turn.loading
                ? RecognitionProgressView(
                    progress: turn.progress,
                    isPhoto: false,
                    isLocal: isLocal,
                    compact: true,
                  )
                : error != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        error,
                        style: t.text.body.copyWith(
                          color: t.warningStrong,
                          height: 1.4,
                        ),
                      ),
                      SizedBox(height: t.space.xs),
                      Wrap(
                        spacing: t.space.xxs,
                        children: [
                          TextButton(
                            onPressed: onRetry,
                            style: TextButton.styleFrom(
                              foregroundColor: t.warningStrong,
                              minimumSize: const Size(0, 32),
                              padding: EdgeInsets.symmetric(
                                horizontal: t.space.xs,
                              ),
                            ),
                            child: const Text('重试'),
                          ),
                          TextButton(
                            onPressed: onManual,
                            style: TextButton.styleFrom(
                              foregroundColor: t.warningStrong,
                              minimumSize: const Size(0, 32),
                              padding: EdgeInsets.symmetric(
                                horizontal: t.space.xs,
                              ),
                            ),
                            child: const Text('先手动添加'),
                          ),
                        ],
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (turn.reply != null)
                        Text(
                          turn.reply!,
                          style: t.text.body.copyWith(height: 1.45),
                        ),
                      if (turn.summary != null) ...[
                        SizedBox(height: t.space.xs),
                        Text(
                          turn.summary!,
                          style: t.text.captionStrong.copyWith(
                            color: t.textSecondary,
                          ),
                        ),
                      ],
                      if (turn.note != null && turn.note!.isNotEmpty) ...[
                        SizedBox(height: t.space.xxs),
                        Text(
                          turn.note!,
                          style: t.text.caption.copyWith(height: 1.4),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _DraftItemCard extends StatelessWidget {
  const _DraftItemCard({
    super.key,
    required this.item,
    required this.onEdit,
    required this.onEditGrams,
    required this.onRemove,
    this.unmatchedPanel,
  });

  final AiFoodItem item;
  final VoidCallback onEdit;
  final VoidCallback onEditGrams;
  final VoidCallback onRemove;
  final Widget? unmatchedPanel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final assumptions = item.fromLibrary
        ? item.assumptions.where((a) => a != '来自本地食物库').toList()
        : item.assumptions;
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
              if (unmatchedPanel == null)
                AppTag(
                  label: item.fromLibrary ? '食物库' : 'AI 估算',
                  foreground: item.fromLibrary
                      ? t.accentStrong
                      : t.warningStrong,
                  background: item.fromLibrary ? t.accentSoft : t.warningSoft,
                ),
              SizedBox(width: t.space.xxs),
              AppIconButton(
                icon: Icons.edit_rounded,
                tooltip: '修改食物',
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
          ?unmatchedPanel,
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
                                formatPortion(
                                  grams: item.grams,
                                  unitLabel: item.unit ?? '',
                                  unitAmount: item.quantity,
                                ),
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
            '蛋白 ${formatNutrient(item.proteinG)}g · 脂肪 '
            '${formatNutrient(item.fatG)}g · 碳水 '
            '${formatNutrient(item.carbsG)}g',
            style: t.text.caption,
          ),
          if (assumptions.isNotEmpty) ...[
            SizedBox(height: t.space.xxs),
            Text(
              '假设：${assumptions.join('；')}',
              style: t.text.caption.copyWith(height: 1.4),
            ),
          ],
        ],
      ),
    );
  }
}

class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.items});

  final List<AiFoodItem> items;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    double sum(double Function(AiFoodItem) pick) =>
        items.fold(0.0, (total, item) => total + pick(item));
    return BentoCard(
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: Text('本次合计', style: t.text.cardTitle)),
              SizedBox(width: t.space.sm),
              Text(
                '${formatNutrient(sum((e) => e.calories))} kcal',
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
                  value: formatNutrient(sum((e) => e.proteinG)),
                  unit: 'g',
                  color: t.protein,
                ),
              ),
              Expanded(
                child: StatColumn(
                  label: '脂肪',
                  value: formatNutrient(sum((e) => e.fatG)),
                  unit: 'g',
                  color: t.fat,
                ),
              ),
              Expanded(
                child: StatColumn(
                  label: '碳水',
                  value: formatNutrient(sum((e) => e.carbsG)),
                  unit: 'g',
                  color: t.carbs,
                ),
              ),
              Expanded(
                child: StatColumn(
                  label: '钠',
                  value: formatNutrient(sum((e) => e.sodiumMg)),
                  unit: 'mg',
                  color: t.sodium,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.loading,
    required this.canSend,
    required this.hintText,
    required this.onChanged,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final bool loading;
  final bool canSend;
  final String hintText;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: EdgeInsets.fromLTRB(
        t.space.lg,
        t.space.xxs,
        t.space.xs,
        t.space.xxs,
      ),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(t.radii.card),
        boxShadow: t.shadows.soft,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              enabled: enabled,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.send,
              onChanged: onChanged,
              onSubmitted: (_) {
                if (canSend) onSend();
              },
              style: t.text.body,
              decoration: InputDecoration(
                hintText: hintText,
                hintMaxLines: 2,
                filled: false,
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(vertical: t.space.sm),
              ),
            ),
          ),
          SizedBox(width: t.space.xs),
          Padding(
            padding: EdgeInsets.only(bottom: t.space.xxs),
            child: Semantics(
              button: true,
              enabled: canSend,
              label: '发送',
              child: PressableScale(
                onTap: canSend ? onSend : null,
                child: Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: canSend ? t.accentStrong : t.cardMuted,
                    shape: BoxShape.circle,
                  ),
                  child: loading
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: t.accentStrong,
                          ),
                        )
                      : Icon(
                          Icons.arrow_upward_rounded,
                          size: 20,
                          color: canSend ? t.onAccent : t.textTertiary,
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
