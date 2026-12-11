part of '../onboarding_screen.dart';

extension on _OnboardingScreenState {
  Widget _stepOne(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s24,
        AppSpacing.s20,
        AppSpacing.s24,
        AppSpacing.s24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '先认识一下你',
            style: TextStyle(
              fontSize: AppFontSizes.s30,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
            ),
          ),
          const SizedBox(height: AppSpacing.s8),
          const Text(
            '只需要几十秒。所有数据默认只保存在这台手机上。',
            style: TextStyle(
              fontSize: AppFontSizes.s13,
              color: AppColors.muted,
              height: 1.5,
            ),
          ),
          const SizedBox(height: AppSpacing.s24),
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
              const SizedBox(width: AppSpacing.s12),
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
          const SizedBox(height: AppSpacing.s16),
          GlassCard(
            radius: AppRadii.r24,
            padding: const EdgeInsets.all(AppSpacing.s18),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ageController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '年龄',
                          suffixText: '岁',
                        ),
                        onChanged: (_) => rebuild(() {}),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s12),
                    Expanded(
                      child: TextField(
                        controller: _heightController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: '身高',
                          suffixText: 'cm',
                        ),
                        onChanged: (_) => rebuild(() {}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.s14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _weightController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: '当前体重',
                          suffixText: 'kg',
                        ),
                        onChanged: (_) => rebuild(() {}),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s12),
                    Expanded(
                      child: TextField(
                        controller: _goalController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: '目标体重',
                          suffixText: 'kg',
                        ),
                        onChanged: (_) => rebuild(() {}),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.s16),
          const GlassCard(
            radius: AppRadii.r20,
            tint: AppColors.mint,
            padding: EdgeInsets.all(AppSpacing.s16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  size: 18,
                  color: AppColors.mint,
                ),
                SizedBox(width: AppSpacing.s10),
                Expanded(
                  child: Text(
                    '基础代谢用 Mifflin-St Jeor 公式估算。后续记录真实体重和活动量后，目标会更贴近你。',
                    style: TextStyle(
                      fontSize: AppFontSizes.s12,
                      color: AppColors.muted,
                      height: 1.55,
                    ),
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
    final preview = _preview;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s24,
        AppSpacing.s20,
        AppSpacing.s24,
        AppSpacing.s24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '你平时动得多吗？',
            style: TextStyle(
              fontSize: AppFontSizes.s30,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
            ),
          ),
          const SizedBox(height: AppSpacing.s8),
          const Text(
            '活动量只用于估算日常消耗，之后会优先读取手机健康数据。',
            style: TextStyle(
              fontSize: AppFontSizes.s13,
              color: AppColors.muted,
              height: 1.5,
            ),
          ),
          const SizedBox(height: AppSpacing.s20),
          for (final option in _activities) ...[
            _ActivityOption(
              data: option,
              selected: _activity == option.key,
              onTap: () => rebuild(() => _activity = option.key),
            ),
            const SizedBox(height: AppSpacing.s10),
          ],
          const SizedBox(height: AppSpacing.s6),
          GlassCard(
            radius: AppRadii.r24,
            padding: const EdgeInsets.all(AppSpacing.s18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '减重速度',
                      style: TextStyle(
                        fontSize: AppFontSizes.s14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${_weeklyRate.toStringAsFixed(2)} kg / 周',
                      style: const TextStyle(
                        fontSize: AppFontSizes.s13,
                        color: AppColors.mint,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: _weeklyRate,
                  min: -1.0,
                  max: -0.25,
                  divisions: 3,
                  activeColor: AppColors.mint,
                  inactiveColor: Colors.white12,
                  label: '${_weeklyRate.toStringAsFixed(2)} kg/周',
                  onChanged: (value) => rebuild(() => _weeklyRate = value),
                ),
                const Text(
                  '建议每周 0.25–0.75 kg。太快容易掉肌肉，也不容易坚持。',
                  style: TextStyle(
                    fontSize: AppFontSizes.s11,
                    color: AppColors.muted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.s14),
          GlassCard(
            radius: AppRadii.r24,
            tint: AppColors.mint,
            padding: const EdgeInsets.all(AppSpacing.s20),
            child: Column(
              children: [
                const Text(
                  '预计每日热量目标',
                  style: TextStyle(
                    fontSize: AppFontSizes.s12,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(height: AppSpacing.s4),
                Text(
                  '${preview.calories}',
                  style: const TextStyle(
                    fontSize: AppFontSizes.s46,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -2,
                    color: AppColors.mint,
                  ),
                ),
                const Text(
                  'kcal / 天',
                  style: TextStyle(
                    fontSize: AppFontSizes.s12,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(height: AppSpacing.s14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    StatColumn(
                      label: '蛋白质',
                      value: preview.macros.proteinG.round().toString(),
                      unit: 'g',
                      color: AppColors.mint,
                    ),
                    StatColumn(
                      label: '脂肪',
                      value: preview.macros.fatG.round().toString(),
                      unit: 'g',
                      color: AppColors.orange,
                    ),
                    StatColumn(
                      label: '碳水',
                      value: preview.macros.carbsG.round().toString(),
                      unit: 'g',
                      color: AppColors.blue,
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.s12),
                Text(
                  '按活动量 ${_activityLabel(_activity)}、每周 ${_weeklyRate.abs().toStringAsFixed(2)} kg 估算；不会低于基础代谢和安全下限。',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: AppFontSizes.s10_5,
                    color: AppColors.muted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepThree(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s24,
        AppSpacing.s20,
        AppSpacing.s24,
        AppSpacing.s24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '最后两件事',
            style: TextStyle(
              fontSize: AppFontSizes.s30,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
            ),
          ),
          const SizedBox(height: AppSpacing.s8),
          const Text(
            '之后都可以在「我的」里修改。',
            style: TextStyle(
              fontSize: AppFontSizes.s13,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: AppSpacing.s22),
          GlassCard(
            radius: AppRadii.r24,
            padding: const EdgeInsets.all(AppSpacing.s18),
            child: Column(
              children: [
                _SwitchRow(
                  icon: Icons.timelapse_rounded,
                  title: '启用 16:8 轻断食',
                  subtitle: '进食窗口 12:00–20:00，其余时间只喝水或无糖茶',
                  value: _fasting,
                  onChanged: (value) => rebuild(() => _fasting = value),
                ),
                const Divider(height: 24),
                _SwitchRow(
                  icon: Icons.watch_rounded,
                  title: '先用演示健康数据',
                  subtitle: '模拟器或还没接 Health Connect 时使用，之后可切换真实数据',
                  value: _demoHealth,
                  onChanged: (value) => rebuild(() => _demoHealth = value),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.s14),
          const GlassCard(
            radius: AppRadii.r22,
            padding: EdgeInsets.all(AppSpacing.s18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.camera_alt_rounded,
                  size: 20,
                  color: AppColors.orange,
                ),
                SizedBox(width: AppSpacing.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '拍照识别先用演示结果',
                        style: TextStyle(
                          fontSize: AppFontSizes.s14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: AppSpacing.s4),
                      Text(
                        '在「我的 → AI 识别」里填入 API Key 后，会用 Qwen3-VL-Plus 识别真实照片。识别结果可以逐项修正。',
                        style: TextStyle(
                          fontSize: AppFontSizes.s11_5,
                          color: AppColors.muted,
                          height: 1.55,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.s16),
          const Center(
            child: Text(
              '本地优先 · 记录只存在你的设备上',
              style: TextStyle(
                fontSize: AppFontSizes.s11,
                color: AppColors.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
