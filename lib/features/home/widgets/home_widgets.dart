part of '../home_screen.dart';

String _greeting(DateTime now) {
  if (now.hour < 11) return '早上好';
  if (now.hour < 14) return '中午好';
  if (now.hour < 18) return '下午好';
  return '晚上好';
}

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
            '演示健康数据 · 可在「我的」中关闭',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.nav.copyWith(color: t.textTertiary),
          ),
        ),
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
    required this.burn,
    required this.bmr,
    required this.activeCalories,
    required this.targets,
    required this.totals,
    required this.onSetTarget,
  });

  final double intake;
  final double remaining;
  final int targetCalories;
  final double burn;
  final double bmr;
  final double activeCalories;
  final MacroTargets? targets;
  final DayTotals totals;
  final VoidCallback onSetTarget;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasTarget = targetCalories > 0;
    final over = hasTarget && remaining < 0;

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
      ),
      RingDatum(
        label: '碳水',
        value: totals.carbsG,
        target: targets?.carbsG ?? 0,
        color: t.carbs,
        unit: 'g',
      ),
      RingDatum(
        label: '脂肪',
        value: totals.fatG,
        target: targets?.fatG ?? 0,
        color: t.fat,
        unit: 'g',
      ),
    ];

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('今日能量', style: t.text.cardTitle)),
              if (hasTarget)
                Text('目标 ${targetCalories.round()} kcal', style: t.text.caption)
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
                      style: t.text.caption,
                    ),
                    SizedBox(height: t.space.xxxs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: AnimatedNumber(
                            value: hasTarget ? remaining.abs() : intake,
                            style: t.text.numberLarge.copyWith(
                              color: over ? t.warningStrong : t.textPrimary,
                            ),
                            semanticsLabel:
                                '${hasTarget ? (over ? '已超出' : '还可吃') : '今日已摄入'} ${(hasTarget ? remaining.abs() : intake).round()} 千卡',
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
                  Text('BMR ${bmr.round()}', style: t.text.caption),
                  SizedBox(height: t.space.xxxs),
                  Text('活动 ${activeCalories.round()}', style: t.text.caption),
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
                  ? t.textTertiary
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
            entryCount == 0 ? '点按开始记录' : '共 ${calories.round()} kcal',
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
  const _SevenDayHalfCard({required this.summaries, required this.deficit});

  final List<DaySummary> summaries;
  final double deficit;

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
    final average = tail.isEmpty
        ? deficit
        : tail.fold<double>(0, (sum, item) => sum + item.deficit) / tail.length;

    return HalfCard(
      semanticLabel: '近 7 天热量缺口',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _HalfHeader(
            icon: Icons.bar_chart_rounded,
            color: t.accent,
            title: '近 7 天缺口',
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            child: MiniBarChart(values: values, height: 40),
          ),
          SizedBox(height: t.space.xxs),
          Text(
            tail.isEmpty
                ? '记录几天后看趋势'
                : '日均 ${average >= 0 ? '+' : ''}${average.round()} kcal',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
          ),
        ],
      ),
    );
  }
}

class _AiCaptureCard extends StatelessWidget {
  const _AiCaptureCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return BentoCard(
      padding: EdgeInsets.all(t.space.lg),
      onTap: onTap,
      semanticLabel: 'AI 拍照识别',
      child: Row(
        children: [
          _DataIcon(icon: Icons.auto_awesome_rounded, color: t.accent),
          SizedBox(width: t.space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('AI 拍照识别', style: t.text.bodyStrong),
                SizedBox(height: t.space.xxxs),
                Text(
                  '拍下餐盘，自动估算热量和营养',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.caption,
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, size: 20, color: t.textTertiary),
        ],
      ),
    );
  }
}
