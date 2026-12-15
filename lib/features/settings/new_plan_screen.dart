import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/nutrition.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

/// Form for starting a new weight-loss plan. The current plan is archived and
/// the daily calorie/macro targets are calculated from the entered values.
class NewPlanScreen extends ConsumerStatefulWidget {
  const NewPlanScreen({super.key});

  @override
  ConsumerState<NewPlanScreen> createState() => _NewPlanScreenState();
}

class _NewPlanScreenState extends ConsumerState<NewPlanScreen> {
  static const _rates = [-0.25, -0.5, -0.75, -1.0];

  late final TextEditingController _name;
  late final TextEditingController _startWeight;
  late final TextEditingController _goalWeight;
  late String _activity;
  late double _weeklyRate;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final profile = ref.read(profileProvider).value;
    final active = ref.read(activePlanProvider).value;
    final logs = ref.read(weightLogsProvider).value ?? const <WeightLog>[];
    final plans = ref.read(weightPlansProvider).value ?? const <WeightPlan>[];
    final currentWeight = logs.isNotEmpty
        ? logs.last.weightKg
        : profile?.weightKg ?? 75;
    final goalWeight = active?.goalWeightKg ?? profile?.goalWeightKg ?? 65;
    final rate = (active?.weeklyRateKg ?? profile?.weeklyRateKg ?? -0.5)
        .abs()
        .clamp(0.25, 1.0);
    _name = TextEditingController(text: '减脂计划 ${plans.length + 1}');
    _startWeight = TextEditingController(
      text: currentWeight.toStringAsFixed(1),
    );
    _goalWeight = TextEditingController(text: goalWeight.toStringAsFixed(1));
    _activity = profile?.activityLevel ?? 'moderate';
    final snapped = ((rate * 4).round() / 4).clamp(0.25, 1.0).toDouble();
    _weeklyRate = -snapped;
    if (!_rates.any((value) => (value - _weeklyRate).abs() < 0.01)) {
      _weeklyRate = -0.5;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _startWeight.dispose();
    _goalWeight.dispose();
    super.dispose();
  }

  _PlanPreview? _preview(Profile? profile) {
    if (profile == null) return null;
    final start = double.tryParse(_startWeight.text.trim()) ?? profile.weightKg;
    final safeStart = start > 0 ? start : profile.weightKg;
    final bmr = NutritionMath.bmr(
      sex: profile.sex,
      weightKg: safeStart,
      heightCm: profile.heightCm,
      age: NutritionMath.ageFromBirthYear(profile.birthYear),
    );
    final active = NutritionMath.estimatedActiveCalories(_activity);
    final deficit = NutritionMath.dailyDeficitFromWeeklyRate(_weeklyRate);
    final calories = NutritionMath.safeCalorieTarget(
      tdee: bmr + active,
      deficit: deficit,
      sex: profile.sex,
    );
    final effective = ((bmr + active) - calories).clamp(0.0, 1000.0).toDouble();
    return _PlanPreview(
      bmr: bmr,
      tdee: bmr + active,
      calories: calories,
      macros: NutritionMath.macrosFor(calories: calories, weightKg: safeStart),
      effectiveDeficit: effective,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final start = double.tryParse(_startWeight.text.trim());
    final goal = double.tryParse(_goalWeight.text.trim());
    if (name.isEmpty) {
      showAppSnack(context, '请填写计划名称', error: true);
      return;
    }
    if (start == null || start < 30 || start > 250) {
      showAppSnack(context, '起始体重请在 30–250 kg 之间', error: true);
      return;
    }
    if (goal == null || goal < 30 || goal > 250) {
      showAppSnack(context, '目标体重请在 30–250 kg 之间', error: true);
      return;
    }
    if ((goal - start).abs() <= 0.2) {
      showAppSnack(context, '目标体重与起始体重太接近，换一个目标吧', error: true);
      return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final plan = await ref
          .read(weightPlanServiceProvider)
          .createPlan(
            name: name,
            startWeightKg: start,
            goalWeightKg: goal,
            weeklyRateKg: _weeklyRate,
            activityLevel: _activity,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text('已开始新计划：${plan.name}')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '创建失败：$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final profile = ref.watch(profileProvider).value;
    final preview = _preview(profile);
    return AppDetailScaffold(
      title: '新建计划',
      subtitle: '会结束当前计划，并保留为历史记录',
      onBack: () => context.pop(),
      bottomBar: PillButton(
        label: '创建计划',
        style: PillButtonStyle.primary,
        icon: Icons.check_rounded,
        expand: true,
        loading: _saving,
        onPressed: _saving ? null : _save,
      ),
      children: [
        const AppSectionTitle(title: '计划名称'),
        AppCard(
          padding: EdgeInsets.all(t.space.card),
          child: _field(
            _name,
            '名称',
            maxLength: 20,
            keyboardType: TextInputType.text,
          ),
        ),
        SizedBox(height: t.space.gap),
        const AppSectionTitle(title: '体重目标'),
        AppCard(
          padding: EdgeInsets.all(t.space.card),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _field(
                  _startWeight,
                  '起始体重',
                  suffix: 'kg',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: _field(
                  _goalWeight,
                  '目标体重',
                  suffix: 'kg',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.gap),
        const AppSectionTitle(title: '速度与活动量'),
        AppCard(
          padding: EdgeInsets.all(t.space.card),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: t.space.sm,
                runSpacing: t.space.xxs,
                children: [
                  Text('减重速度', style: t.text.bodyStrong),
                  Text(
                    '每周 ${_weeklyRate.abs().toStringAsFixed(2)} kg',
                    style: t.text.numberSmall.copyWith(color: t.accentStrong),
                  ),
                ],
              ),
              Slider(
                value: _weeklyRate,
                min: -1.0,
                max: -0.25,
                divisions: 3,
                activeColor: t.accentStrong,
                inactiveColor: t.track,
                label: '${_weeklyRate.toStringAsFixed(2)} kg/周',
                onChanged: (value) => setState(() => _weeklyRate = value),
              ),
              Text('建议每周 0.25–0.75 kg。太快容易掉肌肉，也不容易坚持。', style: t.text.caption),
              SizedBox(height: t.space.md),
              Divider(height: 1, color: t.divider),
              SizedBox(height: t.space.md),
              Text('日常活动量', style: t.text.bodyStrong),
              SizedBox(height: t.space.sm),
              Wrap(
                spacing: t.space.sm,
                runSpacing: t.space.sm,
                children: [
                  for (final option in const [
                    ('sedentary', '久坐'),
                    ('light', '轻度'),
                    ('moderate', '中度'),
                    ('active', '活跃'),
                  ])
                    GlassPill(
                      label: option.$2,
                      selected: _activity == option.$1,
                      onTap: () => setState(() => _activity = option.$1),
                    ),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.gap),
        const AppSectionTitle(title: '每日计划预览'),
        AppCard(
          padding: EdgeInsets.all(t.space.card),
          child: preview == null
              ? Text('还没有个人资料，请先完善资料。', style: t.text.caption)
              : Column(
                  children: [
                    Text('预计每日热量目标', style: t.text.caption),
                    SizedBox(height: t.space.xxs),
                    Text(
                      '${preview.calories}',
                      style: t.text.numberHero.copyWith(color: t.accentStrong),
                    ),
                    Text('kcal / 天', style: t.text.caption),
                    SizedBox(height: t.space.xs),
                    Text(
                      '基础代谢 ${preview.bmr.round()} + 活动 '
                      '${(preview.tdee - preview.bmr).round()} − 缺口 '
                      '${preview.effectiveDeficit.round()} kcal',
                      textAlign: TextAlign.center,
                      style: t.text.caption,
                    ),
                    SizedBox(height: t.space.lg),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        Expanded(
                          child: StatColumn(
                            label: '蛋白质',
                            value: preview.macros.proteinG.round().toString(),
                            unit: 'g',
                            color: t.protein,
                          ),
                        ),
                        Expanded(
                          child: StatColumn(
                            label: '脂肪',
                            value: preview.macros.fatG.round().toString(),
                            unit: 'g',
                            color: t.fat,
                          ),
                        ),
                        Expanded(
                          child: StatColumn(
                            label: '碳水',
                            value: preview.macros.carbsG.round().toString(),
                            unit: 'g',
                            color: t.carbs,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: t.space.md),
                    Text(
                      '按当前资料、起始体重和所选活动量估算，不会低于 '
                      '1200/1500 kcal 的绝对安全下限。',
                      textAlign: TextAlign.center,
                      style: t.text.caption,
                    ),
                  ],
                ),
        ),
        SizedBox(height: t.space.md),
        InlineNotice(
          message:
              '创建后会结束当前计划并保留为历史记录，饮食和体重记录都会保留。'
              '创建后可在「每日目标」里微调，或让 AI 重新生成每日计划。',
          color: t.accentStrong,
        ),
      ],
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? suffix,
    TextInputType? keyboardType,
    int? maxLength,
    ValueChanged<String>? onChanged,
  }) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: t.text.caption),
        SizedBox(height: t.space.xs),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          maxLength: maxLength,
          buildCounter: maxLength == null
              ? null
              : (
                  context, {
                  required currentLength,
                  required isFocused,
                  maxLength,
                }) => null,
          onChanged: onChanged ?? (_) => setState(() {}),
          decoration: InputDecoration(suffixText: suffix),
        ),
      ],
    );
  }
}

class _PlanPreview {
  const _PlanPreview({
    required this.bmr,
    required this.tdee,
    required this.calories,
    required this.macros,
    required this.effectiveDeficit,
  });

  final double bmr;
  final double tdee;
  final int calories;
  final MacroTargets macros;
  final double effectiveDeficit;
}
