import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/weight_plan.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

/// Lists the active weight-loss plan and archived plans, with entry points to
/// start a new plan or reset the current one from today's weight.
class PlansScreen extends ConsumerStatefulWidget {
  const PlansScreen({super.key});

  @override
  ConsumerState<PlansScreen> createState() => _PlansScreenState();
}

class _PlansScreenState extends ConsumerState<PlansScreen> {
  bool _resetting = false;

  Future<void> _resetActive(WeightPlan plan) async {
    if (_resetting) return;
    final ok = await confirmAction(
      context,
      title: '重置当前计划？',
      message:
          '将从当前体重重新开始：第 1 天重新计数，目标进度里程碑清空；'
          '饮食记录、体重历史和每日目标保持不变。',
      confirmLabel: '重置',
    );
    if (!ok || !mounted) return;
    setState(() => _resetting = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final updated = await ref
          .read(weightPlanServiceProvider)
          .resetActivePlan();
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '计划已重置，从 ${updated.startWeightKg.toStringAsFixed(1)} kg 重新开始',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '重置失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final plansAsync = ref.watch(weightPlansProvider);
    final plans = plansAsync.value ?? const <WeightPlan>[];
    final profile = ref.watch(profileProvider).value;
    final logs = ref.watch(weightLogsProvider).value ?? const <WeightLog>[];
    final now = ref.watch(nowProvider).value ?? DateTime.now();

    WeightPlan? active;
    final history = <WeightPlan>[];
    for (final plan in plans) {
      if (plan.isActive && active == null) {
        active = plan;
      } else {
        history.add(plan);
      }
    }

    return AppDetailScaffold(
      title: '减脂计划',
      subtitle: active == null
          ? '每个阶段都可以单独记录和回顾'
          : '${active.name} · 第 ${planDayNumber(active.startAt, now)} 天',
      onBack: () => context.pop(),
      bottomBar: PillButton(
        label: '新建计划',
        style: PillButtonStyle.primary,
        icon: Icons.add_rounded,
        expand: true,
        onPressed: () => context.push('/settings/plans/new'),
      ),
      children: [
        if (active == null && plansAsync.isLoading)
          Padding(
            padding: EdgeInsets.symmetric(vertical: t.space.xxl),
            child: const Center(
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
          )
        else if (active == null)
          BentoCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('还没有进行中的计划', style: t.text.cardTitle),
                SizedBox(height: t.space.xs),
                Text(
                  '新建一个计划，设定起始体重、目标体重和减重速度，每日热量与宏量目标会自动计算。',
                  style: t.text.caption,
                ),
              ],
            ),
          )
        else
          _ActivePlanCard(
            plan: active,
            currentWeightKg: currentPlanWeight(
              plan: active,
              logs: logs,
              fallbackWeightKg: profile?.weightKg,
            ),
            now: now,
            resetting: _resetting,
            onReset: () => _resetActive(active!),
            onEditTargets: () => context.push('/settings/targets'),
          ),
        if (history.isNotEmpty) ...[
          SizedBox(height: t.space.gap),
          AppSectionTitle(
            title: '历史计划',
            subtitle: '共 ${history.length} 个已结束计划',
          ),
          for (final plan in history) ...[
            _HistoryPlanCard(plan: plan),
            SizedBox(height: t.space.sm),
          ],
        ],
      ],
    );
  }
}

class _ActivePlanCard extends StatelessWidget {
  const _ActivePlanCard({
    required this.plan,
    required this.currentWeightKg,
    required this.now,
    required this.resetting,
    required this.onReset,
    required this.onEditTargets,
  });

  final WeightPlan plan;
  final double currentWeightKg;
  final DateTime now;
  final bool resetting;
  final VoidCallback onReset;
  final VoidCallback onEditTargets;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final progress = planWeightProgress(
      startWeightKg: plan.startWeightKg,
      currentWeightKg: currentWeightKg,
      goalWeightKg: plan.goalWeightKg,
    );
    final remaining = (plan.goalWeightKg - currentWeightKg).abs();
    final achieved = remaining <= 0.2;
    final estimated = achieved
        ? null
        : estimatePlanTargetDate(
            currentWeightKg: currentWeightKg,
            goalWeightKg: plan.goalWeightKg,
            weeklyRateKg: plan.weeklyRateKg,
            now: now,
          );

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  plan.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.cardTitle,
                ),
              ),
              SizedBox(width: t.space.sm),
              AppTag(
                label: '进行中',
                icon: Icons.flag_rounded,
                foreground: t.accentStrong,
                background: t.accentSoft,
              ),
            ],
          ),
          SizedBox(height: t.space.xxs),
          Text(
            '第 ${planDayNumber(plan.startAt, now)} 天 · 开始于 '
            '${formatPlanDate(plan.startAt)}',
            style: t.text.caption,
          ),
          SizedBox(height: t.space.lg),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${(progress * 100).round()}%',
                style: t.text.numberLarge.copyWith(color: t.accentStrong),
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(bottom: t.space.xxs),
                  child: Text(
                    achieved
                        ? '已达成目标体重'
                        : '距目标还差 ${remaining.toStringAsFixed(1)} kg',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: t.text.caption.copyWith(
                      color: achieved ? t.accentStrong : null,
                      fontWeight: achieved ? FontWeight.w500 : null,
                    ),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.sm),
          ProgressBar(value: progress, color: t.accentStrong),
          SizedBox(height: t.space.lg),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: StatColumn(
                  label: '起始',
                  value: plan.startWeightKg.toStringAsFixed(1),
                  unit: 'kg',
                  alignment: CrossAxisAlignment.start,
                ),
              ),
              Expanded(
                child: StatColumn(
                  label: '当前',
                  value: currentWeightKg.toStringAsFixed(1),
                  unit: 'kg',
                  alignment: CrossAxisAlignment.start,
                ),
              ),
              Expanded(
                child: StatColumn(
                  label: '目标',
                  value: plan.goalWeightKg.toStringAsFixed(1),
                  unit: 'kg',
                  alignment: CrossAxisAlignment.start,
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.lg),
          Divider(height: 1, color: t.divider),
          SizedBox(height: t.space.md),
          _InfoRow(
            label: '减重速度',
            value: '每周 ${plan.weeklyRateKg.abs().toStringAsFixed(2)} kg',
          ),
          _InfoRow(label: '每日热量目标', value: '${plan.calories} kcal'),
          _InfoRow(label: '每日缺口', value: '${plan.dailyDeficit} kcal'),
          _InfoRow(
            label: '预计达成',
            value: achieved
                ? '已达成'
                : estimated == null
                ? '—'
                : formatPlanDate(estimated),
          ),
          SizedBox(height: t.space.lg),
          Row(
            children: [
              Expanded(
                child: PillButton(
                  label: '调整目标',
                  icon: Icons.tune_rounded,
                  style: PillButtonStyle.secondary,
                  expand: true,
                  onPressed: onEditTargets,
                ),
              ),
              SizedBox(width: t.space.sm),
              Expanded(
                child: PillButton(
                  label: '重置计划',
                  icon: Icons.restart_alt_rounded,
                  style: PillButtonStyle.secondary,
                  expand: true,
                  loading: resetting,
                  onPressed: resetting ? null : onReset,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HistoryPlanCard extends StatelessWidget {
  const _HistoryPlanCard({required this.plan});

  final WeightPlan plan;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final endedAt = plan.endedAt ?? plan.updatedAt;
    return BentoCard(
      padding: EdgeInsets.all(t.space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  plan.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.bodyStrong,
                ),
              ),
              SizedBox(width: t.space.sm),
              AppTag(
                label: '已结束',
                foreground: t.textSecondary,
                background: t.cardMuted,
              ),
            ],
          ),
          SizedBox(height: t.space.xxs),
          Text(
            '${formatPlanDate(plan.startAt)} – ${formatPlanDate(endedAt)}',
            style: t.text.caption,
          ),
          SizedBox(height: t.space.xs),
          Text(
            '${plan.startWeightKg.toStringAsFixed(1)} → '
            '${plan.goalWeightKg.toStringAsFixed(1)} kg · '
            '每周 ${plan.weeklyRateKg.abs().toStringAsFixed(2)} kg · '
            '${plan.calories} kcal',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption.copyWith(color: t.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: t.space.xxs),
      child: Row(
        children: [
          Text(label, style: t.text.caption),
          SizedBox(width: t.space.md),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: t.text.body,
            ),
          ),
        ],
      ),
    );
  }
}
