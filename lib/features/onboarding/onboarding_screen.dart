import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/nutrition.dart';
import '../../core/widgets/common.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _pageController = PageController();
  final _ageController = TextEditingController(text: '30');
  final _heightController = TextEditingController(text: '175');
  final _weightController = TextEditingController(text: '75');
  final _goalController = TextEditingController(text: '65');

  int _step = 0;
  String _sex = 'male';
  String _activity = 'moderate';
  double _weeklyRate = -0.5;
  bool _fasting = true;
  bool _demoHealth = true;
  bool _saving = false;

  @override
  void dispose() {
    _pageController.dispose();
    _ageController.dispose();
    _heightController.dispose();
    _weightController.dispose();
    _goalController.dispose();
    super.dispose();
  }

  int get _age => int.tryParse(_ageController.text.trim()) ?? 30;
  double get _height => double.tryParse(_heightController.text.trim()) ?? 175;
  double get _weight => double.tryParse(_weightController.text.trim()) ?? 75;
  double get _goal => double.tryParse(_goalController.text.trim()) ?? 65;

  NutritionPreview get _preview {
    final bmr = NutritionMath.bmr(
      sex: _sex,
      weightKg: _weight,
      heightCm: _height,
      age: _age,
    );
    final active = NutritionMath.estimatedActiveCalories(_activity);
    final tdee = bmr + active;
    final deficit = NutritionMath.dailyDeficitFromWeeklyRate(_weeklyRate);
    final calories = NutritionMath.safeCalorieTarget(
      tdee: tdee,
      deficit: deficit,
      bmr: bmr,
      sex: _sex,
    );
    return NutritionPreview(
      bmr: bmr,
      tdee: tdee,
      calories: calories,
      macros: NutritionMath.macrosFor(
        calories: calories,
        weightKg: _weight,
      ),
    );
  }

  void _next() {
    if (_step == 0) {
      if (_age < 14 || _age > 80) {
        showAppSnack(context, '年龄请在 14–80 岁之间', error: true);
        return;
      }
      if (_height < 120 || _height > 220) {
        showAppSnack(context, '身高请在 120–220 cm 之间', error: true);
        return;
      }
      if (_weight < 30 || _weight > 250) {
        showAppSnack(context, '体重请在 30–250 kg 之间', error: true);
        return;
      }
      if (_goal < 30 || _goal > 250) {
        showAppSnack(context, '目标体重请在 30–250 kg 之间', error: true);
        return;
      }
    }
    if (_step < 2) {
      setState(() => _step++);
      _pageController.animateToPage(
        _step,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    _save();
  }

  void _back() {
    if (_step == 0) return;
    setState(() => _step--);
    _pageController.animateToPage(
      _step,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final db = ref.read(databaseProvider);
      final preview = _preview;
      final now = DateTime.now();
      await db.saveProfile(
        ProfilesCompanion.insert(
          sex: _sex,
          birthYear: now.year - _age,
          heightCm: _height,
          weightKg: _weight,
          goalWeightKg: _goal,
          activityLevel: _activity,
          weeklyRateKg: _weeklyRate,
          onboardingDone: const Value(true),
        ),
      );
      await db.addTarget(
        TargetsCompanion.insert(
          calories: preview.calories,
          proteinG: preview.macros.proteinG,
          fatG: preview.macros.fatG,
          carbsG: preview.macros.carbsG,
          sodiumMg: preview.macros.sodiumMg,
        ),
      );
      await db.setSetting(
        SettingsKeys.fastingEnabled,
        _fasting.toString(),
      );
      await db.setSetting(SettingsKeys.fastingStartHour, '12');
      await db.setSetting(SettingsKeys.fastingEndHour, '20');
      await db.setSetting(SettingsKeys.fastingProtocol, '16:8');
      await db.setSetting(SettingsKeys.demoHealth, _demoHealth.toString());
      await db.setSetting(SettingsKeys.notificationsEnabled, 'false');
      await db.setSetting(SettingsKeys.aiEnabled, 'true');
      if (!mounted) return;
      setState(() => _saving = false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '保存失败：$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [AppColors.mint, AppColors.mintDeep],
                        ),
                      ),
                      child: const Icon(
                        Icons.eco_rounded,
                        size: 19,
                        color: Color(0xFF04241A),
                      ),
                    ),
                    const SizedBox(width: 9),
                    const Text(
                      '轻卡',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                    const Spacer(),
                    for (var i = 0; i < 3; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.only(left: 6),
                        width: i == _step ? 22 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: i <= _step
                              ? AppColors.mint
                              : Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: PageView(
                  controller: _pageController,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    _stepOne(context),
                    _stepTwo(context),
                    _stepThree(context),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Row(
                  children: [
                    if (_step > 0) ...[
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _saving ? null : _back,
                          child: const Text('上一步'),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      flex: _step > 0 ? 2 : 1,
                      child: FilledButton(
                        onPressed: _saving ? null : _next,
                        child: _saving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Color(0xFF04241A),
                                ),
                              )
                            : Text(_step == 2 ? '开始使用' : '下一步'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stepOne(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '先认识一下你',
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            '只需要几十秒。所有数据默认只保存在这台手机上。',
            style: TextStyle(
              fontSize: 13,
              color: AppColors.muted,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: _ChoiceCard(
                  icon: Icons.male_rounded,
                  title: '男生',
                  selected: _sex == 'male',
                  onTap: () => setState(() => _sex = 'male'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _ChoiceCard(
                  icon: Icons.female_rounded,
                  title: '女生',
                  selected: _sex == 'female',
                  onTap: () => setState(() => _sex = 'female'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          GlassCard(
            radius: 24,
            padding: const EdgeInsets.all(18),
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
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _heightController,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: '身高',
                          suffixText: 'cm',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _weightController,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: '当前体重',
                          suffixText: 'kg',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _goalController,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: '目标体重',
                          suffixText: 'kg',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          GlassCard(
            radius: 20,
            tint: AppColors.mint,
            padding: const EdgeInsets.all(16),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.auto_awesome_rounded,
                    size: 18, color: AppColors.mint),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '基础代谢用 Mifflin-St Jeor 公式估算。后续记录真实体重和活动量后，目标会更贴近你。',
                    style: TextStyle(
                      fontSize: 12,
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
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '你平时动得多吗？',
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            '活动量只用于估算日常消耗，之后会优先读取手机健康数据。',
            style: TextStyle(
              fontSize: 13,
              color: AppColors.muted,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 20),
          for (final option in _activities) ...[
            _ActivityOption(
              data: option,
              selected: _activity == option.key,
              onTap: () => setState(() => _activity = option.key),
            ),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 6),
          GlassCard(
            radius: 24,
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '减重速度',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${_weeklyRate.toStringAsFixed(2)} kg / 周',
                      style: const TextStyle(
                        fontSize: 13,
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
                  onChanged: (value) => setState(() => _weeklyRate = value),
                ),
                const Text(
                  '建议每周 0.25–0.75 kg。太快容易掉肌肉，也不容易坚持。',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.muted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          GlassCard(
            radius: 24,
            tint: AppColors.mint,
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                const Text(
                  '预计每日热量目标',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${preview.calories}',
                  style: const TextStyle(
                    fontSize: 46,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -2,
                    color: AppColors.mint,
                  ),
                ),
                const Text(
                  'kcal / 天',
                  style: TextStyle(fontSize: 12, color: AppColors.muted),
                ),
                const SizedBox(height: 14),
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
                      color: const Color(0xFF7FB2FF),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '按活动量 ${_activityLabel(_activity)}、每周 ${_weeklyRate.abs().toStringAsFixed(2)} kg 估算；不会低于基础代谢和安全下限。',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 10.5,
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
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '最后两件事',
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            '之后都可以在「我的」里修改。',
            style: TextStyle(fontSize: 13, color: AppColors.muted),
          ),
          const SizedBox(height: 22),
          GlassCard(
            radius: 24,
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                _SwitchRow(
                  icon: Icons.timelapse_rounded,
                  title: '启用 16:8 轻断食',
                  subtitle: '进食窗口 12:00–20:00，其余时间只喝水或无糖茶',
                  value: _fasting,
                  onChanged: (value) => setState(() => _fasting = value),
                ),
                const Divider(height: 24),
                _SwitchRow(
                  icon: Icons.watch_rounded,
                  title: '先用演示健康数据',
                  subtitle: '模拟器或还没接 Health Connect 时使用，之后可切换真实数据',
                  value: _demoHealth,
                  onChanged: (value) => setState(() => _demoHealth = value),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          GlassCard(
            radius: 22,
            padding: const EdgeInsets.all(18),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.camera_alt_rounded, size: 20, color: AppColors.orange),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '拍照识别先用演示结果',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        '在「我的 → AI 识别」里填入 API Key 后，会用 Qwen3-VL-Plus 识别真实照片。识别结果可以逐项修正。',
                        style: TextStyle(
                          fontSize: 11.5,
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
          const SizedBox(height: 16),
          const Center(
            child: Text(
              '本地优先 · 记录只存在你的设备上',
              style: TextStyle(fontSize: 11, color: AppColors.muted),
            ),
          ),
        ],
      ),
    );
  }
}

class NutritionPreview {
  const NutritionPreview({
    required this.bmr,
    required this.tdee,
    required this.calories,
    required this.macros,
  });

  final double bmr;
  final double tdee;
  final int calories;
  final MacroTargets macros;
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.icon,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.mint.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.045),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? AppColors.mint.withValues(alpha: 0.6)
                : Colors.white.withValues(alpha: 0.10),
          ),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              size: 28,
              color: selected ? AppColors.mint : AppColors.muted,
            ),
            const SizedBox(height: 7),
            Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: selected ? AppColors.mint : AppColors.text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityOption extends StatelessWidget {
  const _ActivityOption({
    required this.data,
    required this.selected,
    required this.onTap,
  });

  final _ActivityData data;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.mint.withValues(alpha: 0.10)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? AppColors.mint.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.09),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: (selected ? AppColors.mint : AppColors.muted)
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                data.icon,
                size: 20,
                color: selected ? AppColors.mint : AppColors.muted,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    data.title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppColors.mint : AppColors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    data.subtitle,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              const Icon(
                Icons.check_circle_rounded,
                size: 20,
                color: AppColors.mint,
              ),
          ],
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 21, color: AppColors.mint),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.muted,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
        Switch.adaptive(
          value: value,
          activeThumbColor: AppColors.mint,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _ActivityData {
  const _ActivityData({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  final String key;
  final String title;
  final String subtitle;
  final IconData icon;
}

const _activities = [
  _ActivityData(
    key: 'sedentary',
    title: '久坐',
    subtitle: '办公室为主，几乎不运动',
    icon: Icons.chair_rounded,
  ),
  _ActivityData(
    key: 'light',
    title: '轻度活动',
    subtitle: '每周 1–3 次轻运动',
    icon: Icons.directions_walk_rounded,
  ),
  _ActivityData(
    key: 'moderate',
    title: '中度活动',
    subtitle: '每周 3–5 次运动',
    icon: Icons.directions_run_rounded,
  ),
  _ActivityData(
    key: 'active',
    title: '活跃',
    subtitle: '每周 6 次以上或体力工作',
    icon: Icons.fitness_center_rounded,
  ),
];

String _activityLabel(String key) => switch (key) {
      'sedentary' => '久坐',
      'light' => '轻度',
      'moderate' => '中度',
      'active' => '活跃',
      _ => '中度',
    };
