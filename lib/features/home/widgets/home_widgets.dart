part of '../home_screen.dart';

String _clock(Duration duration) {
  final safe = duration.isNegative ? Duration.zero : duration;
  final minutes = safe.inMinutes.remainder(60).toString().padLeft(2, '0');
  return '${safe.inHours}:$minutes';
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

class _EnergyCard extends StatelessWidget {
  const _EnergyCard({
    required this.intake,
    required this.remaining,
    required this.targetCalories,
    required this.bmr,
    required this.activeCalories,
    required this.activitySource,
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

  /// Compact source label shown after the activity number, e.g. `通知`.
  final String? activitySource;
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
          SizedBox(height: t.space.lg),
          RingGroup(rings: rings),
          SizedBox(height: t.space.lg),
          Container(height: t.space.hairline, color: t.divider),
          SizedBox(height: t.space.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasTarget ? (over ? '已超出' : '还可吃') : '今日已摄入',
                      style: t.text.caption.copyWith(
                        color: over ? overColor : null,
                      ),
                    ),
                    SizedBox(height: t.space.xxxs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: AnimatedNumber(
                            value: hasTarget ? remaining.abs() : intake,
                            fractionDigits: 1,
                            formatter: formatNutrient,
                            style: t.text.numberLarge.copyWith(
                              color: over ? overColor : t.textPrimary,
                            ),
                            semanticsLabel:
                                '${hasTarget ? (over ? '已超出' : '还可吃') : '今日已摄入'} '
                                '${formatNutrient(hasTarget ? remaining.abs() : intake)} 千卡',
                          ),
                        ),
                        SizedBox(width: t.space.xs),
                        Text('kcal', style: t.text.unit),
                      ],
                    ),
                  ],
                ),
              ),
              SizedBox(width: t.space.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('基础代谢 ${bmr.round()}', style: t.text.caption),
                  SizedBox(height: t.space.xxxs),
                  Text(
                    activitySource == null
                        ? '活动 ${activeCalories.round()}'
                        : '活动 ${activeCalories.round()} · $activitySource',
                    style: t.text.caption,
                  ),
                  SizedBox(height: t.space.xxxs),
                  Text(
                    '计划缺口 ${plannedDeficit.round()}',
                    style: t.text.caption.copyWith(
                      color: plannedDeficit > 0 ? t.accentStrong : null,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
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
        children: [
          _HalfHeader(
            icon: Icons.timelapse_rounded,
            color: accent,
            title: '轻断食',
          ),
          const Spacer(),
          Text(
            plan.enabled ? _clock(status.remaining(now)) : '未开启',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.numberLarge.copyWith(color: accent),
          ),
          SizedBox(height: t.space.xxxs),
          Text(
            plan.enabled ? '${status.label} · ${plan.protocol}' : '三餐模式',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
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
        children: [
          _HalfHeader(
            icon: Icons.monitor_weight_outlined,
            color: t.fat,
            title: '体重',
          ),
          const Spacer(),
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
                : '较首次 ${change > 0 ? '+' : ''}${change.toStringAsFixed(1)} kg',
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
        children: [
          _HalfHeader(
            icon: Icons.restaurant_rounded,
            color: t.carbs,
            title: '今日记录',
          ),
          const Spacer(),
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
            entryCount == 0 ? '点按开始记录' : '共 ${formatNutrient(calories)} kcal',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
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
        children: [
          _HalfHeader(
            icon: Icons.bar_chart_rounded,
            color: t.accent,
            title: '近 7 天实际缺口',
          ),
          const Spacer(),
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
    );
  }
}
