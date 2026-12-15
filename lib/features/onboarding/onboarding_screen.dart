import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/services/weight_plan_service.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/nutrition.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/fasting_plan_picker.dart';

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
  FastingMealPlan _fastingMealPlan = FastingMealPlan.threeMeals;
  bool _demoHealth = true;
  bool _notificationHealth = true;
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
      await db.setSetting(
        SettingsKeys.fastingMealPlan,
        _fastingMealPlan.storageValue,
      );
      // Save the effective deficit, not the requested weekly-rate deficit:
      // when the absolute safety floor raises the calorie target, the plan's
      // real deficit is smaller and the home "计划缺口" label must match it.
      final effectiveDeficit = (preview.tdee - preview.calories)
          .clamp(0.0, 1000.0)
          .toDouble();
      await db.setSetting(
        SettingsKeys.fixedDeficit,
        effectiveDeficit.round().toString(),
      );
      await db.setSetting(SettingsKeys.demoHealth, _demoHealth.toString());
      await db.setSetting(
        SettingsKeys.notificationHealthEnabled,
        _notificationHealth.toString(),
      );
      await db.setSetting(SettingsKeys.notificationsEnabled, 'false');
      await db.setSetting(SettingsKeys.aiEnabled, 'true');
      await WeightPlanService(db).ensureActivePlan(now: now);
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
    final t = context.tokens;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  t.space.xxl,
                  t.space.md,
                  t.space.xxl,
                  t.space.xxs,
                ),
                child: Row(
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
                        Icons.eco_rounded,
                        size: AppMetrics.iconGlyphSize,
                        color: t.accentStrong,
                      ),
                    ),
                    SizedBox(width: t.space.md),
                    Text('轻卡', style: t.text.section),
                    const Spacer(),
                    for (var i = 0; i < 3; i++)
                      AnimatedContainer(
                        duration: AppMotion.duration(context, AppMotion.nav),
                        curve: AppMotion.easeOut,
                        margin: EdgeInsets.only(left: t.space.xs),
                        width: i == _step ? 22 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: i == _step
                              ? t.accentStrong
                              : i < _step
                              ? t.accent
                              : t.divider,
                          borderRadius: BorderRadius.circular(t.radii.pill),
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
                padding: EdgeInsets.fromLTRB(
                  t.space.xxl,
                  t.space.sm,
                  t.space.xxl,
                  t.space.lg,
                ),
                child: Row(
                  children: [
                    if (_step > 0) ...[
                      Expanded(
                        child: PillButton(
                          label: '上一步',
                          onPressed: _saving ? null : _back,
                          height: AppMetrics.primaryButtonHeight,
                        ),
                      ),
                      SizedBox(width: t.space.md),
                    ],
                    Expanded(
                      flex: _step > 0 ? 2 : 1,
                      child: PillButton(
                        label: _step == 2 ? '开始使用' : '下一步',
                        onPressed: _saving ? null : _next,
                        style: PillButtonStyle.primary,
                        expand: true,
                        height: AppMetrics.primaryButtonHeight,
                        loading: _saving,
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
