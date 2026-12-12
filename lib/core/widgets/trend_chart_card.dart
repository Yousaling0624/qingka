import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../db/app_database.dart';
import '../models/models.dart';
import '../theme/app_tokens.dart';
import '../utils/dates.dart';
import 'app_card.dart';
import 'empty_state.dart';

/// Weight trend card. Fewer than two points shows a friendly placeholder
/// instead of an empty chart. The y-axis is padded to min-2..max+2 and a goal
/// outside that range becomes an arrow hint rather than an invisible line.
class WeightTrendCard extends StatelessWidget {
  const WeightTrendCard({
    super.key,
    required this.weights,
    required this.goalWeight,
    required this.onAddWeight,
  });

  final List<WeightLog> weights;
  final double? goalWeight;
  final VoidCallback onAddWeight;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasChart = weights.length >= 2;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('体重趋势', style: t.text.cardTitle),
              const Spacer(),
              if (hasChart)
                TextButton(onPressed: onAddWeight, child: const Text('记录体重')),
            ],
          ),
          if (!hasChart) ...[
            SizedBox(height: t.space.xs),
            if (weights.isNotEmpty) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    weights.last.weightKg.toStringAsFixed(1),
                    style: t.text.numberHero,
                  ),
                  SizedBox(width: t.space.xxs),
                  Padding(
                    padding: EdgeInsets.only(bottom: t.space.xxs),
                    child: Text('kg', style: t.text.caption),
                  ),
                  SizedBox(width: t.space.sm),
                  Padding(
                    padding: EdgeInsets.only(bottom: t.space.xxs),
                    child: Text('首次记录', style: t.text.caption),
                  ),
                ],
              ),
              SizedBox(height: t.space.sm),
            ],
            EmptyState(
              icon: Icons.monitor_weight_outlined,
              title: '再记录几天，就能看到趋势',
              message: '至少两次记录后，会画出一条属于你的曲线。',
              action: FilledButton.tonal(
                onPressed: onAddWeight,
                child: const Text('记录体重'),
              ),
            ),
          ] else ...[
            _WeightHeader(weights: weights, goalWeight: goalWeight),
            SizedBox(height: t.space.md),
            if (goalWeight != null && !_goalInRange())
              _GoalHint(goalWeight: goalWeight!, above: goalWeight! > _maxY),
            if (goalWeight != null && !_goalInRange())
              SizedBox(height: t.space.sm),
            SizedBox(
              height: 200,
              child: _WeightChart(
                weights: weights,
                goalWeight: goalWeight,
                minY: _minY,
                maxY: _maxY,
                drawGoal: _goalInRange(),
              ),
            ),
            SizedBox(height: t.space.sm),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _LegendDot(color: t.accent, label: '体重'),
                if (goalWeight != null && _goalInRange()) ...[
                  SizedBox(width: t.space.lg),
                  _LegendDot(color: t.warning, label: '目标'),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  double get _minY =>
      weights.map((weight) => weight.weightKg).reduce(math.min) - 2;

  double get _maxY =>
      weights.map((weight) => weight.weightKg).reduce(math.max) + 2;

  bool _goalInRange() {
    final goal = goalWeight;
    if (goal == null) return false;
    return goal >= _minY && goal <= _maxY;
  }
}

class _WeightHeader extends StatelessWidget {
  const _WeightHeader({required this.weights, required this.goalWeight});

  final List<WeightLog> weights;
  final double? goalWeight;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final current = weights.last.weightKg;
    final change = current - weights.first.weightKg;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(current.toStringAsFixed(1), style: t.text.numberLarge),
            SizedBox(width: t.space.xxs),
            Padding(
              padding: EdgeInsets.only(bottom: t.space.xxs),
              child: Text('kg', style: t.text.caption),
            ),
            const Spacer(),
            if (goalWeight != null)
              Flexible(
                child: Padding(
                  padding: EdgeInsets.only(bottom: t.space.xxs),
                  child: Text(
                    '目标 ${goalWeight!.toStringAsFixed(1)} kg',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: t.text.caption,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          '较首次 ${change > 0 ? '+' : ''}${change.toStringAsFixed(1)} kg',
          style: t.text.caption.copyWith(
            color: change <= 0 ? t.accentStrong : t.warningStrong,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _GoalHint extends StatelessWidget {
  const _GoalHint({required this.goalWeight, required this.above});

  final double goalWeight;
  final bool above;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      children: [
        Icon(
          above ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
          size: 14,
          color: t.warningStrong,
        ),
        SizedBox(width: t.space.xxs),
        Text(
          '目标 ${goalWeight.toStringAsFixed(1)} kg',
          style: t.text.caption.copyWith(
            color: t.warningStrong,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _WeightChart extends StatelessWidget {
  const _WeightChart({
    required this.weights,
    required this.goalWeight,
    required this.minY,
    required this.maxY,
    required this.drawGoal,
  });

  final List<WeightLog> weights;
  final double? goalWeight;
  final double minY;
  final double maxY;
  final bool drawGoal;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final range = maxY - minY;
    final interval = range <= 4.5 ? 1.0 : (range / 4).ceilToDouble();
    final spots = [
      for (var i = 0; i < weights.length; i++)
        FlSpot(i.toDouble(), weights[i].weightKg),
    ];
    final goalSpots = goalWeight == null
        ? <FlSpot>[]
        : [
            FlSpot(0, goalWeight!),
            FlSpot((weights.length - 1).toDouble(), goalWeight!),
          ];

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: (weights.length - 1).toDouble(),
        minY: minY,
        maxY: maxY,
        clipData: const FlClipData.all(),
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: interval,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: t.divider, strokeWidth: 1),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 38,
              interval: interval,
              getTitlesWidget: (value, meta) => SideTitleWidget(
                meta: meta,
                space: 6,
                child: Text(
                  interval < 1
                      ? value.toStringAsFixed(1)
                      : value.round().toString(),
                  style: t.text.caption,
                ),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: 1,
              getTitlesWidget: (value, meta) {
                final index = value.round();
                if (index < 0 || index >= weights.length) {
                  return const SizedBox.shrink();
                }
                if (weights.length > 5 &&
                    index % 2 != 0 &&
                    index != weights.length - 1) {
                  return const SizedBox.shrink();
                }
                return SideTitleWidget(
                  meta: meta,
                  space: 6,
                  child: Text(
                    formatShortDate(weights[index].loggedAt),
                    style: t.text.caption,
                  ),
                );
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => t.card,
            getTooltipItems: (spots) => [
              for (final spot in spots)
                LineTooltipItem(
                  '${spot.y.toStringAsFixed(1)} kg',
                  t.text.captionStrong.copyWith(color: t.textPrimary),
                ),
            ],
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            curveSmoothness: 0.25,
            color: t.accent,
            barWidth: 2.5,
            isStrokeCapRound: true,
            dotData: FlDotData(
              show: true,
              getDotPainter: (spot, percent, barData, index) =>
                  FlDotCirclePainter(
                    radius: 3,
                    color: t.accent,
                    strokeWidth: 0,
                  ),
            ),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  t.accent.withValues(alpha: 0.20),
                  t.accent.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
          if (drawGoal && goalSpots.isNotEmpty)
            LineChartBarData(
              spots: goalSpots,
              color: t.warning,
              barWidth: 1.4,
              dashArray: const [5, 4],
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(show: false),
            ),
        ],
      ),
    );
  }
}

/// Daily deficit bars. Zero-intake days get a small gray stub so the legend
/// "未记录 = 浅灰" remains visible without faking a deficit.
class DeficitTrendCard extends StatelessWidget {
  const DeficitTrendCard({super.key, required this.summaries});

  final List<DaySummary> summaries;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasData = summaries.any((summary) => summary.intake > 0);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('每日热量缺口', style: t.text.cardTitle),
          const SizedBox(height: 2),
          Text('缺口为正，超出为负', style: t.text.caption),
          SizedBox(height: t.space.md),
          if (!hasData)
            const EmptyState(
              icon: Icons.bar_chart_rounded,
              title: '记录几天后，这里会出现每日缺口',
              message: '有饮食记录后，柱子才会开始出现。',
            )
          else ...[
            SizedBox(height: 190, child: _DeficitChart(summaries: summaries)),
            SizedBox(height: t.space.sm),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: t.space.lg,
              runSpacing: t.space.xs,
              children: [
                _LegendDot(color: t.accent, label: '缺口'),
                _LegendDot(color: t.warning, label: '超出'),
                _LegendDot(color: t.divider, label: '未记录'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _DeficitChart extends StatelessWidget {
  const _DeficitChart({required this.summaries});

  final List<DaySummary> summaries;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    var maxAbs = 200.0;
    for (final summary in summaries) {
      maxAbs = math.max(maxAbs, summary.deficit.abs());
    }
    final maxY = maxAbs + 100;
    final minY = -maxY;
    final interval = math.max(100.0, ((maxY - minY) / 4).roundToDouble());
    final missingStub = maxY * 0.012;

    return BarChart(
      BarChartData(
        minY: minY,
        maxY: maxY,
        alignment: BarChartAlignment.spaceAround,
        groupsSpace: 4,
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: interval,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: t.divider, strokeWidth: 1),
        ),
        borderData: FlBorderData(show: false),
        extraLinesData: ExtraLinesData(
          horizontalLines: [
            HorizontalLine(
              y: 0,
              color: t.textTertiary.withValues(alpha: 0.45),
              strokeWidth: 1,
            ),
          ],
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 38,
              interval: interval,
              getTitlesWidget: (value, meta) => SideTitleWidget(
                meta: meta,
                space: 6,
                child: Text(value.round().toString(), style: t.text.caption),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: 1,
              getTitlesWidget: (value, meta) {
                final index = value.round();
                if (index < 0 || index >= summaries.length) {
                  return const SizedBox.shrink();
                }
                final every = summaries.length > 14 ? 5 : 3;
                if (index % every != 0 && index != summaries.length - 1) {
                  return const SizedBox.shrink();
                }
                return SideTitleWidget(
                  meta: meta,
                  space: 6,
                  child: Text(
                    formatShortDate(summaries[index].day),
                    style: t.text.caption,
                  ),
                );
              },
            ),
          ),
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => t.card,
            getTooltipItem: (group, groupIndex, rod, rodIndex) {
              final summary = summaries[group.x];
              final label = summary.intake > 0
                  ? '${summary.deficit.round()} kcal'
                  : '未记录';
              return BarTooltipItem(
                label,
                t.text.captionStrong.copyWith(color: t.textPrimary),
              );
            },
          ),
        ),
        barGroups: [
          for (var i = 0; i < summaries.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: summaries[i].intake > 0
                      ? summaries[i].deficit
                      : missingStub,
                  color: summaries[i].intake <= 0
                      ? t.divider
                      : summaries[i].deficit >= 0
                      ? t.accent
                      : t.warning,
                  width: 8,
                  borderRadius: BorderRadius.circular(t.radii.dot),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        SizedBox(width: t.space.xxs + 1),
        Text(label, style: t.text.caption),
      ],
    );
  }
}
