import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/nutrition.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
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
  late final TextEditingController _deficit;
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
    final storedDeficit = ref.read(plannedDeficitProvider);
    _deficit = TextEditingController(
      text:
          (storedDeficit > 0
                  ? storedDeficit
                  : NutritionMath.defaultPlannedDeficit)
              .round()
              .toString(),
    );
  }

  @override
  void dispose() {
    _calories.dispose();
    _protein.dispose();
    _fat.dispose();
    _carbs.dispose();
    _sodium.dispose();
    _deficit.dispose();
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
        _deficit.text = deficit.round().toString();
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
    final deficit = double.tryParse(_deficit.text.trim());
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
    if (deficit == null || deficit < 0 || deficit > 1000) {
      showAppSnack(context, '每日热量缺口请在 0–1000 kcal 之间', error: true);
      return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final db = ref.read(databaseProvider);
      await db.transaction(() async {
        await db.addTarget(
          TargetsCompanion.insert(
            calories: calories,
            proteinG: protein,
            fatG: fat,
            carbsG: carbs,
            sodiumMg: sodium,
            manual: const Value(true),
          ),
        );
        await db.setSetting(
          SettingsKeys.fixedDeficit,
          deficit.round().toString(),
        );
      });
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
    final t = context.tokens;
    return AppDetailScaffold(
      title: '每日目标',
      onBack: () => context.pop(),
      bottomBar: PillButton(
        label: '保存为目标',
        style: PillButtonStyle.primary,
        icon: Icons.check_rounded,
        expand: true,
        loading: _saving,
        onPressed: _saving ? null : _save,
      ),
      children: [
        const AppSectionTitle(title: '热量与宏量'),
        AppCard(
          padding: EdgeInsets.all(t.space.card),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _field(
                _calories,
                '热量',
                'kcal',
                keyboardType: TextInputType.number,
              ),
              SizedBox(height: t.space.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _field(_protein, '蛋白质', 'g')),
                  SizedBox(width: t.space.md),
                  Expanded(child: _field(_fat, '脂肪', 'g')),
                ],
              ),
              SizedBox(height: t.space.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _field(_carbs, '碳水', 'g')),
                  SizedBox(width: t.space.md),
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
        SizedBox(height: t.space.gap),
        const AppSectionTitle(title: '减脂计划'),
        AppCard(
          padding: EdgeInsets.all(t.space.card),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _field(
                _deficit,
                '每日热量缺口',
                'kcal',
                keyboardType: TextInputType.number,
              ),
              SizedBox(height: t.space.sm),
              Text(
                '首页「还可吃」= 基础代谢 + 活动消耗 − 计划缺口 − 今日摄入。建议 300–500 kcal；填 0 表示不预设缺口。',
                style: t.text.caption.copyWith(color: t.textSecondary),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.gap),
        PillButton(
          label: _calculating ? '计算中…' : '按资料和活动量自动计算',
          icon: Icons.auto_awesome_rounded,
          expand: true,
          onPressed: _calculating ? null : _autoCalculate,
        ),
        SizedBox(height: t.space.gap),
        Container(
          padding: EdgeInsets.all(t.space.md),
          decoration: BoxDecoration(
            color: t.cardMuted,
            borderRadius: BorderRadius.circular(t.radii.small),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.shield_outlined, size: 18, color: t.accentStrong),
              SizedBox(width: t.space.sm),
              Expanded(
                child: Text(
                  '自动计算使用 Mifflin-St Jeor 基础代谢 + 近 7 天活动热量，并按每周减重速度算缺口。每日摄入不会低于 1200/1500 kcal 的安全下限；首页和趋势页使用同一套缺口口径。',
                  style: t.text.caption.copyWith(color: t.textSecondary),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String suffix, {
    TextInputType? keyboardType,
  }) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: t.text.caption),
        SizedBox(height: t.space.xs),
        TextField(
          controller: controller,
          keyboardType:
              keyboardType ??
              const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(suffixText: suffix),
        ),
      ],
    );
  }
}
