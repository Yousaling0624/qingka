part of '../onboarding_screen.dart';

extension on _OnboardingScreenState {
  Widget _stepOne(BuildContext context) {
    final t = context.tokens;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        t.space.xxl,
        t.space.xl,
        t.space.xxl,
        t.space.xxl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('先认识一下你', style: t.text.pageTitle),
          SizedBox(height: t.space.sm),
          Text('只需要几十秒。所有数据默认只保存在这台手机上。', style: t.text.subtitle),
          SizedBox(height: t.space.xxl),
          Row(
            children: [
              Expanded(
                child: _ChoiceCard(
                  icon: Icons.male_rounded,
                  title: '男生',
                  selected: _sex == 'male',
                  onTap: () => rebuild(() => _sex = 'male'),
                ),
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: _ChoiceCard(
                  icon: Icons.female_rounded,
                  title: '女生',
                  selected: _sex == 'female',
                  onTap: () => rebuild(() => _sex = 'female'),
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.lg),
          AppCard(
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _LabeledNumberField(
                        label: '年龄',
                        controller: _ageController,
                        unit: '岁',
                        onChanged: (_) => rebuild(() {}),
                      ),
                    ),
                    SizedBox(width: t.space.md),
                    Expanded(
                      child: _LabeledNumberField(
                        label: '身高',
                        controller: _heightController,
                        unit: 'cm',
                        decimal: true,
                        onChanged: (_) => rebuild(() {}),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: t.space.lg),
                Row(
                  children: [
                    Expanded(
                      child: _LabeledNumberField(
                        label: '当前体重',
                        controller: _weightController,
                        unit: 'kg',
                        decimal: true,
                        onChanged: (_) => rebuild(() {}),
                      ),
                    ),
                    SizedBox(width: t.space.md),
                    Expanded(
                      child: _LabeledNumberField(
                        label: '目标体重',
                        controller: _goalController,
                        unit: 'kg',
                        decimal: true,
                        onChanged: (_) => rebuild(() {}),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(height: t.space.lg),
          AppCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: AppMetrics.iconTileSize,
                  height: AppMetrics.iconTileSize,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: t.accentSoft,
                    borderRadius: BorderRadius.circular(t.radii.iconTile),
                  ),
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    size: AppMetrics.iconGlyphSize,
                    color: t.accentStrong,
                  ),
                ),
                SizedBox(width: t.space.md),
                Expanded(
                  child: Text(
                    '基础代谢用 Mifflin-St Jeor 公式估算。后续记录真实体重和活动量后，目标会更贴近你。',
                    style: t.text.caption,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepTwo(BuildContext context) {
    final t = context.tokens;
    final preview = _preview;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        t.space.xxl,
        t.space.xl,
        t.space.xxl,
        t.space.xxl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('你平时动得多吗？', style: t.text.pageTitle),
          SizedBox(height: t.space.sm),
          Text('活动量只用于估算日常消耗，之后会优先读取手机健康数据。', style: t.text.subtitle),
          SizedBox(height: t.space.xl),
          for (final option in _activities) ...[
            _ActivityOption(
              data: option,
              selected: _activity == option.key,
              onTap: () => rebuild(() => _activity = option.key),
            ),
            SizedBox(height: t.space.sm),
          ],
          SizedBox(height: t.space.xs),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('减重速度', style: t.text.bodyStrong),
                    const Spacer(),
                    Text(
                      '${_weeklyRate.toStringAsFixed(2)} kg / 周',
                      style: t.text.numberSmall.copyWith(color: t.accentStrong),
                    ),
                  ],
                ),
                SizedBox(height: t.space.xs),
                Slider(
                  value: _weeklyRate,
                  min: -1.0,
                  max: -0.25,
                  divisions: 3,
                  activeColor: t.accentStrong,
                  inactiveColor: t.track,
                  label: '${_weeklyRate.toStringAsFixed(2)} kg/周',
                  onChanged: (value) => rebuild(() => _weeklyRate = value),
                ),
                Text(
                  '建议每周 0.25–0.75 kg。太快容易掉肌肉，也不容易坚持。',
                  style: t.text.caption,
                ),
              ],
            ),
          ),
          SizedBox(height: t.space.lg),
          AppCard(
            child: Column(
              children: [
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.symmetric(
                    horizontal: t.space.lg,
                    vertical: t.space.lg,
                  ),
                  decoration: BoxDecoration(
                    color: t.cardMuted,
                    borderRadius: BorderRadius.circular(t.radii.small),
                  ),
                  child: Column(
                    children: [
                      Text('预计每日热量目标', style: t.text.caption),
                      SizedBox(height: t.space.xxs),
                      Text(
                        '${preview.calories}',
                        style: t.text.numberHero.copyWith(
                          color: t.accentStrong,
                        ),
                      ),
                      Text('kcal / 天', style: t.text.caption),
                    ],
                  ),
                ),
                SizedBox(height: t.space.lg),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    StatColumn(
                      label: '蛋白质',
                      value: preview.macros.proteinG.round().toString(),
                      unit: 'g',
                      color: t.protein,
                    ),
                    StatColumn(
                      label: '脂肪',
                      value: preview.macros.fatG.round().toString(),
                      unit: 'g',
                      color: t.fat,
                    ),
                    StatColumn(
                      label: '碳水',
                      value: preview.macros.carbsG.round().toString(),
                      unit: 'g',
                      color: t.carbs,
                    ),
                  ],
                ),
                SizedBox(height: t.space.md),
                Text(
                  '按活动量 ${_activityLabel(_activity)}、每周 ${_weeklyRate.abs().toStringAsFixed(2)} kg 估算；不会低于 1200/1500 kcal 的绝对安全下限。',
                  textAlign: TextAlign.center,
                  style: t.text.caption,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepThree(BuildContext context) {
    final t = context.tokens;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        t.space.xxl,
        t.space.xl,
        t.space.xxl,
        t.space.xxl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('最后几步', style: t.text.pageTitle),
          SizedBox(height: t.space.sm),
          Text('之后都可以在「我的」里修改。', style: t.text.subtitle),
          SizedBox(height: t.space.xl),
          AppCard(
            child: Column(
              children: [
                _SwitchRow(
                  icon: Icons.timelapse_rounded,
                  title: '启用 16:8 轻断食',
                  subtitle: '进食窗口 12:00–20:00，其余时间只喝水或无糖茶',
                  value: _fasting,
                  onChanged: (value) => rebuild(() => _fasting = value),
                ),
                if (_fasting) ...[
                  SizedBox(height: t.space.lg),
                  Container(height: t.space.hairline, color: t.divider),
                  SizedBox(height: t.space.md),
                  Text('选择 16:8 方案', style: t.text.bodyStrong),
                  SizedBox(height: t.space.xxxs),
                  Text('两种都按 16:8 执行，之后可在「我的 → 轻断食」修改。', style: t.text.caption),
                  SizedBox(height: t.space.md),
                  FastingPlanPicker(
                    selected: _fastingMealPlan,
                    startHour: 12,
                    embedded: true,
                    onChanged: (plan) => rebuild(() => _fastingMealPlan = plan),
                  ),
                ],
                SizedBox(height: t.space.lg),
                _SwitchRow(
                  icon: Icons.watch_rounded,
                  title: '先用演示健康数据',
                  subtitle: '模拟器或还没接 Health Connect 时使用，之后可切换真实数据',
                  value: _demoHealth,
                  onChanged: (value) => rebuild(() => _demoHealth = value),
                ),
                SizedBox(height: t.space.lg),
                _SwitchRow(
                  icon: Icons.notifications_active_rounded,
                  title: '从健康通知读取活动热量',
                  subtitle: '华为运动健康等 App；稍后在「我的 → 健康数据」开启通知使用权',
                  value: _notificationHealth,
                  onChanged: (value) =>
                      rebuild(() => _notificationHealth = value),
                ),
              ],
            ),
          ),
          SizedBox(height: t.space.lg),
          AppCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: AppMetrics.iconTileSize,
                  height: AppMetrics.iconTileSize,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: t.warningSoft,
                    borderRadius: BorderRadius.circular(t.radii.iconTile),
                  ),
                  child: Icon(
                    Icons.camera_alt_rounded,
                    size: AppMetrics.iconGlyphSize,
                    color: t.warningStrong,
                  ),
                ),
                SizedBox(width: t.space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('拍照识别可云端或离线', style: t.text.bodyStrong),
                      SizedBox(height: t.space.xxs),
                      Text(
                        '在「我的 → AI 功能」填入 Base URL、模型和 API Key 后可用视觉模型识别真实照片；也可以下载 2B 本地模型，不连 API 离线识别。识别结果可以逐项修正。',
                        style: t.text.caption,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: t.space.xl),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.lock_outline_rounded, size: 14, color: t.textTertiary),
              SizedBox(width: t.space.xs),
              Text('本地优先 · 记录只存在你的设备上', style: t.text.caption),
            ],
          ),
        ],
      ),
    );
  }
}
