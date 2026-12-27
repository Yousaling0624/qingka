part of '../home_screen.dart';

String _clock(Duration duration) {
  final safe = duration.isNegative ? Duration.zero : duration;
  final minutes = safe.inMinutes.remainder(60).toString().padLeft(2, '0');
  return '${safe.inHours}:$minutes';
}

class _DailyTipLine extends StatelessWidget {
  const _DailyTipLine({required this.tip, required this.fromAi});

  final String tip;
  final bool fromAi;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: t.space.xxxs),
          child: Icon(
            fromAi
                ? Icons.auto_awesome_rounded
                : Icons.tips_and_updates_outlined,
            size: AppSpacing.s16,
            color: fromAi ? t.featureAi : t.textTertiary,
          ),
        ),
        SizedBox(width: t.space.xs),
        Expanded(
          child: Text(
            tip,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
          ),
        ),
      ],
    );
  }
}

class _DemoLine extends StatelessWidget {
  const _DemoLine();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      children: [
        Container(
          width: 4,
          height: 4,
          decoration: BoxDecoration(
            color: t.textTertiary,
            shape: BoxShape.circle,
          ),
        ),
        SizedBox(width: t.space.xs),
        Flexible(
          child: Text(
            '演示健康数据 · 在「我的 → 健康数据」接入真实数据',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
          ),
        ),
        Icon(Icons.chevron_right_rounded, size: 16, color: t.textTertiary),
      ],
    );
  }
}

class _DataIcon extends StatelessWidget {
  const _DataIcon({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      width: AppMetrics.iconTileSize,
      height: AppMetrics.iconTileSize,
      decoration: BoxDecoration(
        color: t.tintOf(color),
        borderRadius: BorderRadius.circular(t.radii.iconTile),
      ),
      child: Icon(icon, size: AppMetrics.iconGlyphSize, color: color),
    );
  }
}

class _HalfHeader extends StatelessWidget {
  const _HalfHeader({
    required this.icon,
    required this.color,
    required this.title,
  });

  final IconData icon;
  final Color color;
  final String title;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      children: [
        _DataIcon(icon: icon, color: color),
        SizedBox(width: t.space.sm),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.cardTitle,
          ),
        ),
      ],
    );
  }
}

/// Two half-width cards that share the taller card's height. A minimum height
/// keeps the rhythm on regular screens while intrinsic sizing lets the pair
/// grow instead of clipping at large text scales.
class _HalfCardRow extends StatelessWidget {
  const _HalfCardRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppMetrics.halfCardHeight),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(width: t.space.gap),
              Expanded(child: children[i]),
            ],
          ],
        ),
      ),
    );
  }
}

class _EnergyCard extends StatelessWidget {
  const _EnergyCard({
    required this.intake,
    required this.remaining,
    required this.targetCalories,
    required this.bmr,
    required this.activeCalories,
    required this.plannedDeficit,
    required this.targets,
    required this.totals,
    required this.onSetTarget,
  });

  final double intake;
  final double remaining;
  final int targetCalories;
  final double bmr;
  final double activeCalories;
  final double plannedDeficit;
  final MacroTargets? targets;
  final DayTotals totals;
  final VoidCallback onSetTarget;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasTarget = targetCalories > 0;
    final over = hasTarget && remaining < 0;
    final overColor = t.excess;

    // Calories already show their target in the header; the gram rings also
    // get the inline recommendation so the macro goals are visible at a glance.
    final rings = [
      RingDatum(
        label: '热量',
        value: intake,
        target: targetCalories.toDouble(),
        color: t.accent,
        unit: 'kcal',
      ),
      RingDatum(
        label: '蛋白质',
        value: totals.proteinG,
        target: targets?.proteinG ?? 0,
        color: t.protein,
        unit: 'g',
        showTarget: true,
      ),
      RingDatum(
        label: '碳水',
        value: totals.carbsG,
        target: targets?.carbsG ?? 0,
        color: t.carbs,
        unit: 'g',
        showTarget: true,
      ),
      RingDatum(
        label: '脂肪',
        value: totals.fatG,
        target: targets?.fatG ?? 0,
        color: t.fat,
        unit: 'g',
        showTarget: true,
      ),
    ];

    final heroLabel = hasTarget ? (over ? '已超出' : '还可吃') : '今日已摄入';
    final heroValue = hasTarget ? remaining.abs() : intake;

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('今日能量', style: t.text.cardTitle)),
              if (targets != null)
                Text(
                  '目标 ${formatNutrient(targetCalories)} kcal',
                  style: t.text.caption,
                )
              else
                TextButton(onPressed: onSetTarget, child: const Text('设置目标')),
            ],
          ),
          SizedBox(height: t.space.md),
          Text(
            heroLabel,
            style: t.text.captionStrong.copyWith(
              color: over ? overColor : t.textSecondary,
            ),
          ),
          SizedBox(height: t.space.xxs),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: AnimatedNumber(
                  value: heroValue,
                  fractionDigits: 1,
                  formatter: formatNutrient,
                  style: t.text.numberHero.copyWith(
                    color: over ? overColor : t.textPrimary,
                  ),
                  semanticsLabel: '$heroLabel ${formatNutrient(heroValue)} 千卡',
                ),
              ),
              SizedBox(width: t.space.xs),
              Text('kcal', style: t.text.unit),
            ],
          ),
          SizedBox(height: t.space.lg),
          RingGroup(rings: rings),
          SizedBox(height: t.space.md),
          Container(height: t.space.hairline, color: t.divider),
          SizedBox(height: t.space.md),
          Wrap(
            spacing: t.space.lg,
            runSpacing: t.space.xs,
            children: [
              _MetaStat(label: '基础代谢', value: '${bmr.round()}'),
              _MetaStat(label: '近7天活动', value: '${activeCalories.round()}'),
              _MetaStat(
                label: '计划缺口',
                value: '${plannedDeficit.round()}',
                valueColor: plannedDeficit > 0 ? t.accentStrong : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Quiet label/value pair for secondary energy facts. The [Wrap] around these
/// lets them flow onto a second line at narrow widths or large text scales.
class _MetaStat extends StatelessWidget {
  const _MetaStat({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(label, style: t.text.caption),
        SizedBox(width: t.space.xxs),
        Text(
          value,
          style: t.text.captionStrong.copyWith(
            color: valueColor ?? t.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _FastingHalfCard extends StatelessWidget {
  const _FastingHalfCard({
    required this.plan,
    required this.status,
    required this.now,
    required this.onTap,
  });

  final FastingPlan plan;
  final FastingStatus status;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = plan.enabled ? t.fasting : t.textSecondary;
    return HalfCard(
      onTap: onTap,
      semanticLabel: '轻断食设置',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _HalfHeader(
            icon: Icons.timelapse_rounded,
            color: accent,
            title: '轻断食',
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                plan.enabled ? _clock(status.remaining(now)) : '未开启',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.text.numberLarge.copyWith(color: accent),
              ),
              SizedBox(height: t.space.xxxs),
              Text(
                plan.enabled
                    ? '${status.label} · ${plan.mealPlan.label}'
                    : '三餐模式',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.text.caption,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WeightHalfCard extends StatelessWidget {
  const _WeightHalfCard({
    required this.weights,
    required this.fallbackWeight,
    required this.onTap,
  });

  final List<WeightLog> weights;
  final double fallbackWeight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final current = weights.isNotEmpty ? weights.last.weightKg : fallbackWeight;
    final change = weights.length > 1
        ? weights.last.weightKg - weights.first.weightKg
        : null;

    return HalfCard(
      onTap: onTap,
      semanticLabel: '记录体重',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _HalfHeader(
            icon: Icons.monitor_weight_outlined,
            color: t.fat,
            title: '体重',
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: AnimatedNumber(
                      value: current,
                      fractionDigits: 1,
                      style: t.text.numberLarge,
                      semanticsLabel: '当前体重 ${current.toStringAsFixed(1)} 千克',
                    ),
                  ),
                  SizedBox(width: t.space.xxs),
                  Text('kg', style: t.text.caption),
                ],
              ),
              SizedBox(height: t.space.xxxs),
              Text(
                change == null
                    ? '点按记录体重'
                    : '较首次 ${change > 0 ? '+' : ''}'
                          '${change.toStringAsFixed(1)} kg',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.text.caption.copyWith(
                  color: change == null
                      ? t.textSecondary
                      : change <= 0
                      ? t.accentStrong
                      : t.warningStrong,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TodayHalfCard extends StatelessWidget {
  const _TodayHalfCard({
    required this.entryCount,
    required this.calories,
    required this.onTap,
  });

  final int entryCount;
  final double calories;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return HalfCard(
      onTap: onTap,
      semanticLabel: '打开今日记录',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _HalfHeader(
            icon: Icons.restaurant_rounded,
            color: t.carbs,
            title: '今日记录',
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: AnimatedNumber(
                      value: entryCount.toDouble(),
                      style: t.text.numberLarge,
                      semanticsLabel: '今日 $entryCount 条记录',
                    ),
                  ),
                  SizedBox(width: t.space.xxs),
                  Text('条', style: t.text.caption),
                ],
              ),
              SizedBox(height: t.space.xxxs),
              Text(
                entryCount == 0
                    ? '点按开始记录'
                    : '共 ${formatNutrient(calories)} kcal',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.text.caption,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SevenDayHalfCard extends StatelessWidget {
  const _SevenDayHalfCard({
    required this.summaries,
    required this.deficit,
    required this.plannedDeficit,
  });

  final List<DaySummary> summaries;
  final double deficit;
  final double plannedDeficit;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tail = summaries.length > 7
        ? summaries.sublist(summaries.length - 7)
        : summaries;
    final values = List<double>.filled(7, 0);
    for (var i = 0; i < tail.length; i++) {
      values[7 - tail.length + i] = tail[i].deficit;
    }
    final logged = tail.where((summary) => summary.isLogged).toList();
    final average = logged.isEmpty
        ? deficit
        : logged.fold<double>(0, (sum, item) => sum + item.deficit) /
              logged.length;

    return HalfCard(
      semanticLabel: '近 7 天热量缺口',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _HalfHeader(
            icon: Icons.bar_chart_rounded,
            color: t.accent,
            title: '近 7 天实际缺口',
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: MiniBarChart(values: values, height: 40),
              ),
              SizedBox(height: t.space.xxs),
              Text(
                logged.isEmpty
                    ? '记录几天后看趋势'
                    : plannedDeficit > 0
                    ? '日均 ${average >= 0 ? '+' : ''}${formatNutrient(average)} · '
                          '计划 ${formatNutrient(plannedDeficit)}'
                    : '日均 ${average >= 0 ? '+' : ''}${formatNutrient(average)} kcal',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.text.caption,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
