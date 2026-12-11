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

part 'widgets/onboarding_steps.dart';

part 'widgets/onboarding_widgets.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  /// Used by section builders in part files; extensions cannot call
  /// the protected [setState] directly.
  void rebuild(VoidCallback fn) => setState(fn);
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
      macros: NutritionMath.macrosFor(calories: calories, weightKg: _weight),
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
      await db.setSetting(SettingsKeys.fastingEnabled, _fasting.toString());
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
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.s24,
                  AppSpacing.s12,
                  AppSpacing.s24,
                  AppSpacing.s4,
                ),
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
                        color: AppColors.onMint,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s9),
                    const Text(
                      '轻卡',
                      style: TextStyle(
                        fontSize: AppFontSizes.s18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                    const Spacer(),
                    for (var i = 0; i < 3; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.only(left: AppSpacing.s6),
                        width: i == _step ? 22 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: i <= _step
                              ? AppColors.mint
                              : Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(AppRadii.r99),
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
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.s20,
                  AppSpacing.s8,
                  AppSpacing.s20,
                  AppSpacing.s16,
                ),
                child: Row(
                  children: [
                    if (_step > 0) ...[
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _saving ? null : _back,
                          child: const Text('上一步'),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.s12),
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
                                  color: AppColors.onMint,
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
}
