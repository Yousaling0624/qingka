import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/services/ai_target_service.dart';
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
  late double _weeklyRate;
  bool _saving = false;
  bool _calculating = false;
  TargetPlan? _lastPlan;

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
    _deficit = TextEditingController(text: storedDeficit.round().toString());
    final profile = ref.read(profileProvider).value;
    final activePlan = ref.read(activePlanProvider).value;
    final profileRate =
        activePlan?.weeklyRateKg ?? profile?.weeklyRateKg ?? -0.5;
    if (storedDeficit > 0) {
      _weeklyRate = NutritionMath.weeklyRateFromDailyDeficit(storedDeficit)
          .clamp(-1.0, -0.25)
          .toDouble();
    } else {
      _weeklyRate = -(profileRate.abs().clamp(0.25, 1.0).toDouble());
    }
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

  Future<void> _autoCalculate({bool forceAi = false}) async {
    if (_calculating) return;
    setState(() => _calculating = true);
    try {
      final db = ref.read(databaseProvider);
      final profile = await db.getProfile();
      if (profile == null) {
        if (!mounted) return;
        showAppSnack(context, '还没有个人资料', error: true);
        return;
      }
      final health = await ref.read(todayHealthProvider.future);
      final active = await ref
          .read(healthServiceProvider)
          .sevenDayAverageActiveCalories();
      final history = await ref.read(daySummariesProvider.future);
      final weights = await ref.read(weightLogsProvider.future);
      final currentTarget = await ref.read(targetsProvider.future);
      final config = await ref.read(aiConfigProvider.future);
      final typedDeficit = double.tryParse(_deficit.text.trim());
      final plan = await ref
          .read(targetPlanServiceProvider)
          .plan(
            profile: profile,
            health: health,
            sevenDayActiveCalories: active,
            history: history,
            weights: weights,
            currentTarget: currentTarget,
            currentDeficit: typedDeficit ?? ref.read(plannedDeficitProvider),
            weeklyRateKg: _weeklyRate,
            config: config,
            forceAi: forceAi,
          );
      if (!mounted) return;
      setState(() {
        _calories.text = plan.calories.toString();
        _protein.text = plan.proteinG.round().toString();
        _fat.text = plan.fatG.round().toString();
        _carbs.text = plan.carbsG.round().toString();
        _sodium.text = plan.sodiumMg.toString();
        _deficit.text = plan.deficit.round().toString();
        _lastPlan = plan;
      });
      final message = switch (plan.source) {
        TargetPlanSource.ai => 'AI 已生成每日计划，保存后生效',
        TargetPlanSource.aiCache => '已使用今天生成的 AI 计划，保存后生效',
        TargetPlanSource.local =>
          plan.error == null
              ? '已按资料和活动量生成计划，保存后生效'
              : 'AI 计划失败，已用本地公式：${plan.error}',
      };
      showAppSnack(context, message, error: plan.error != null);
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
        await ref
            .read(weightPlanServiceProvider)
            .syncTargets(
              calories: calories,
              proteinG: protein,
              fatG: fat,
              carbsG: carbs,
              sodiumMg: sodium,
              deficitKcal: deficit,
            );
        final profile = await db.getProfile();
        if (profile != null) {
          await db.updateProfilePlan(weeklyRateKg: _weeklyRate);
          await ref
              .read(weightPlanServiceProvider)
              .syncProfileGoals(
                goalWeightKg: profile.goalWeightKg,
                weeklyRateKg: _weeklyRate,
                activityLevel: profile.activityLevel,
              );
        }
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

  String _aiUnavailableHint(AiConfig? config) {
    if (config != null && !config.enabled) {
      return 'AI 功能已关闭，当前用本地公式生成计划；在「我的 → AI 功能」重新启用并配置云端 API 后可让 AI 自动计划。';
    }
    if (config?.engine == AiEngine.local) {
      return '当前识别方式为本地模型，AI 自动计划仅在云端 API 模式可用；在「我的 → AI 功能」切回云端 API 后可让 AI 自动计划。';
    }
    if (config?.hasKey == true) {
      return '云端 API 配置不完整，当前用本地公式生成计划；在「我的 → AI 功能」完善 Base URL 和模型后可让 AI 自动计划。';
    }
    return '未配置 AI，当前用本地公式生成计划；在「我的 → AI 功能」填写 Key 后可让 AI 自动计划。';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final config = ref.watch(aiConfigProvider).value;
    final aiReady = config?.isChatReady ?? false;
    return AppDetailScaffold(
      title: '每日目标',
      onBack: () => context.pop(),
      bottomBar: PillButton(
        label: '保存为目标',
        style: PillButtonStyle.primary,
        icon: Icons.check_rounded,
        expand: true,
        loading: _saving,
        onPressed: (_saving || _calculating) ? null : _save,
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
                enabled: !_calculating,
              ),
              SizedBox(height: t.space.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _field(_protein, '蛋白质', 'g', enabled: !_calculating),
                  ),
                  SizedBox(width: t.space.md),
                  Expanded(
                    child: _field(_fat, '脂肪', 'g', enabled: !_calculating),
                  ),
                ],
              ),
              SizedBox(height: t.space.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _field(_carbs, '碳水', 'g', enabled: !_calculating),
                  ),
                  SizedBox(width: t.space.md),
                  Expanded(
                    child: _field(
                      _sodium,
                      '钠',
                      'mg',
                      keyboardType: TextInputType.number,
                      enabled: !_calculating,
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
                enabled: !_calculating,
                onChanged: (value) {
                  final parsed = double.tryParse(value.trim());
                  if (parsed == null || !parsed.isFinite || parsed <= 0) return;
                  final derived = NutritionMath.weeklyRateFromDailyDeficit(
                    parsed,
                  ).clamp(-1.0, -0.25).toDouble();
                  if ((derived - _weeklyRate).abs() > 0.005) {
                    setState(() => _weeklyRate = derived);
                  }
                },
              ),
              SizedBox(height: t.space.md),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: t.space.sm,
                runSpacing: t.space.xxs,
                children: [
                  Text('每周减重速度', style: t.text.bodyStrong),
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
                divisions: 15,
                activeColor: t.accentStrong,
                inactiveColor: t.track,
                label: '${_weeklyRate.abs().toStringAsFixed(2)} kg/周',
                onChanged: _calculating
                    ? null
                    : (value) => setState(() {
                        _weeklyRate = value;
                        _deficit.text =
                            NutritionMath.dailyDeficitFromWeeklyRate(value)
                                .round()
                                .toString();
                      }),
              ),
              Text(
                '对应每日缺口约 ${NutritionMath.dailyDeficitFromWeeklyRate(_weeklyRate).round()} kcal/天（1 kg 脂肪 ≈ 7700 kcal）。拖动速度会同步更新上面的每日缺口，AI 自动计划会按你设定的缺口生成热量与宏量。',
                style: t.text.caption.copyWith(color: t.textSecondary),
              ),
              SizedBox(height: t.space.sm),
              Text(
                '每日缺口也可直接填写，建议 300–500 kcal，填 0 表示不预设缺口。首页「还可吃」= 基础代谢 + 近 7 天平均活动 − 计划缺口 − 今日摄入。',
                style: t.text.caption.copyWith(color: t.textSecondary),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.gap),
        PillButton(
          label: _calculating
              ? (aiReady ? 'AI 计划生成中…' : '计算中…')
              : (aiReady ? 'AI 自动计划' : '按资料和活动量自动计算'),
          icon: aiReady ? Icons.auto_awesome_rounded : Icons.calculate_rounded,
          expand: true,
          onPressed: _calculating ? null : () => _autoCalculate(),
        ),
        if (aiReady && !_calculating) ...[
          SizedBox(height: t.space.xs),
          TextButton(
            onPressed: () => _autoCalculate(forceAi: true),
            child: const Text('重新生成 AI 计划'),
          ),
        ],
        if (!aiReady && !_calculating) ...[
          SizedBox(height: t.space.xs),
          Text(
            _aiUnavailableHint(config),
            style: t.text.caption.copyWith(color: t.textSecondary),
          ),
        ],
        if (_lastPlan != null) ...[
          SizedBox(height: t.space.sm),
          Text(
            _planSummary(_lastPlan!),
            style: t.text.caption.copyWith(color: t.textSecondary),
          ),
        ],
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
                  '自动计划优先读取 Health Connect 基础代谢；活动量使用近 7 个完整日的均值，不满 7 天时按已有完整日平均，第一天还没有完整日均值时按资料里的活动水平估算。AI 会结合近 14 天饮食和体重，并严格按你设定的每周减重速度/每日缺口安排热量与宏量，不会擅自改回默认缺口；结果当天缓存，避免刷新时跳动。每日摄入不会低于 1200/1500 kcal 的绝对安全下限；可以低于 BMR，缺口由饮食和活动共同创造。',
                  style: t.text.caption.copyWith(color: t.textSecondary),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _planSummary(TargetPlan plan) {
    final bmrSource = plan.bmrFromHealth ? 'Health Connect' : '公式估算';
    final activeSource = plan.activeFromHealth
        ? 'Health Connect 完整日均'
        : '按活动水平估算';
    final buffer = StringBuffer()
      ..write('基础代谢 ${plan.bmr.round()} kcal（$bmrSource）')
      ..write(' + 活动 ${plan.activeCalories.round()} kcal（$activeSource）')
      ..write(' − 缺口 ${plan.deficit.round()} kcal');
    if (plan.deficitAdjusted) {
      buffer.write('（原计划 ${plan.requestedDeficit!.round()}，受安全下限限制）');
    }
    buffer.write(' → 目标 ${plan.calories} kcal');
    final reason = plan.reason;
    if (reason != null && reason.isNotEmpty) {
      final trimmed = reason.length > 120
          ? '${reason.substring(0, 120)}…'
          : reason;
      buffer.write('\nAI：$trimmed');
    }
    return buffer.toString();
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String suffix, {
    TextInputType? keyboardType,
    bool enabled = true,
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
          enabled: enabled,
          keyboardType:
              keyboardType ??
              const TextInputType.numberWithOptions(decimal: true),
          onChanged: onChanged,
          decoration: InputDecoration(suffixText: suffix),
        ),
      ],
    );
  }
}
