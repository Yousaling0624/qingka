import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/nutrition.dart';
import '../../core/widgets/common.dart';

class TargetsScreen extends ConsumerStatefulWidget {
  const TargetsScreen({super.key});

  @override
  ConsumerState<TargetsScreen> createState() => _TargetsScreenState();
}

class _TargetsScreenState extends ConsumerState<TargetsScreen> {
  late final TextEditingController _calories;
  late final TextEditingController _protein;
  late final TextEditingController _fat;
  late final TextEditingController _carbs;
  late final TextEditingController _sodium;
  bool _saving = false;
  bool _calculating = false;

  @override
  void initState() {
    super.initState();
    final target = ref.read(targetsProvider).value;
    _calories = TextEditingController(text: target?.calories.toString() ?? '');
    _protein = TextEditingController(
      text: target == null ? '' : target.proteinG.round().toString(),
    );
    _fat = TextEditingController(
      text: target == null ? '' : target.fatG.round().toString(),
    );
    _carbs = TextEditingController(
      text: target == null ? '' : target.carbsG.round().toString(),
    );
    _sodium = TextEditingController(
      text: target?.sodiumMg.toString() ?? '2000',
    );
  }

  @override
  void dispose() {
    _calories.dispose();
    _protein.dispose();
    _fat.dispose();
    _carbs.dispose();
    _sodium.dispose();
    super.dispose();
  }

  Future<void> _autoCalculate() async {
    if (_calculating) return;
    setState(() => _calculating = true);
    try {
      final profile = await ref.read(databaseProvider).getProfile();
      if (profile == null) {
        if (!mounted) return;
        showAppSnack(context, '还没有个人资料', error: true);
        return;
      }
      final active = await ref
          .read(healthServiceProvider)
          .sevenDayAverageActiveCalories();
      final activeValue = active > 0
          ? active
          : NutritionMath.estimatedActiveCalories(profile.activityLevel);
      final bmr = NutritionMath.bmr(
        sex: profile.sex,
        weightKg: profile.weightKg,
        heightCm: profile.heightCm,
        age: NutritionMath.ageFromBirthYear(profile.birthYear),
      );
      final tdee = bmr + activeValue;
      final deficit = NutritionMath.dailyDeficitFromWeeklyRate(
        profile.weeklyRateKg,
      );
      final calories = NutritionMath.safeCalorieTarget(
        tdee: tdee,
        deficit: deficit,
        bmr: bmr,
        sex: profile.sex,
      );
      final macros = NutritionMath.macrosFor(
        calories: calories,
        weightKg: profile.weightKg,
      );
      setState(() {
        _calories.text = calories.toString();
        _protein.text = macros.proteinG.round().toString();
        _fat.text = macros.fatG.round().toString();
        _carbs.text = macros.carbsG.round().toString();
        _sodium.text = macros.sodiumMg.toString();
      });
      if (!mounted) return;
      showAppSnack(context, active > 0 ? '已按近 7 天活动量计算' : '已按资料中的活动量估算');
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '计算失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _calculating = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final calories = int.tryParse(_calories.text.trim());
    final protein = double.tryParse(_protein.text.trim());
    final fat = double.tryParse(_fat.text.trim());
    final carbs = double.tryParse(_carbs.text.trim());
    final sodium = int.tryParse(_sodium.text.trim());
    if (calories == null || calories < 800 || calories > 6000) {
      showAppSnack(context, '热量目标请在 800–6000 kcal 之间', error: true);
      return;
    }
    if (protein == null ||
        fat == null ||
        carbs == null ||
        protein < 0 ||
        fat < 0 ||
        carbs < 0) {
      showAppSnack(context, '宏量目标请填写非负数字', error: true);
      return;
    }
    if (sodium == null || sodium < 0 || sodium > 10000) {
      showAppSnack(context, '钠目标请在 0–10000 mg 之间', error: true);
      return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(databaseProvider)
          .addTarget(
            TargetsCompanion.insert(
              calories: calories,
              proteinG: protein,
              fatG: fat,
              carbsG: carbs,
              sodiumMg: sodium,
              manual: const Value(true),
            ),
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('每日目标已更新')));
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
                  AppSpacing.s16,
                  AppSpacing.s8,
                  AppSpacing.s16,
                  AppSpacing.s4,
                ),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: '返回',
                      onTap: () => context.pop(),
                    ),
                    const SizedBox(width: AppSpacing.s12),
                    const Expanded(
                      child: Text(
                        '每日目标',
                        style: TextStyle(
                          fontSize: AppFontSizes.s21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.s20,
                    AppSpacing.s10,
                    AppSpacing.s20,
                    AppSpacing.s32,
                  ),
                  children: [
                    GlassCard(
                      radius: AppRadii.r24,
                      padding: const EdgeInsets.all(AppSpacing.s16),
                      child: Column(
                        children: [
                          _field(
                            _calories,
                            '热量',
                            'kcal',
                            keyboardType: TextInputType.number,
                          ),
                          const SizedBox(height: AppSpacing.s12),
                          Row(
                            children: [
                              Expanded(child: _field(_protein, '蛋白质', 'g')),
                              const SizedBox(width: AppSpacing.s10),
                              Expanded(child: _field(_fat, '脂肪', 'g')),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.s12),
                          Row(
                            children: [
                              Expanded(child: _field(_carbs, '碳水', 'g')),
                              const SizedBox(width: AppSpacing.s10),
                              Expanded(
                                child: _field(
                                  _sodium,
                                  '钠',
                                  'mg',
                                  keyboardType: TextInputType.number,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s12),
                    OutlinedButton.icon(
                      onPressed: _calculating ? null : _autoCalculate,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 46),
                      ),
                      icon: _calculating
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_awesome_rounded, size: 18),
                      label: const Text('按资料和活动量自动计算'),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    const GlassCard(
                      radius: AppRadii.r20,
                      padding: EdgeInsets.all(AppSpacing.s15),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.shield_outlined,
                            size: 17,
                            color: AppColors.mint,
                          ),
                          SizedBox(width: AppSpacing.s9),
                          Expanded(
                            child: Text(
                              '自动计算使用 Mifflin-St Jeor 基础代谢 + 近 7 天活动热量，并按每周减重速度算缺口。目标不会低于基础代谢或 1200/1500 kcal 的安全下限。',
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
                    const SizedBox(height: AppSpacing.s20),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.check_rounded, size: 19),
                        label: Text(_saving ? '保存中…' : '保存为目标'),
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

  Widget _field(
    TextEditingController controller,
    String label,
    String suffix, {
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: controller,
      keyboardType:
          keyboardType ?? const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label, suffixText: suffix),
    );
  }
}
