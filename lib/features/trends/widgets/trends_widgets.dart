part of '../trends_screen.dart';

class _WeightDialog extends StatefulWidget {
  const _WeightDialog({required this.initial});

  final double initial;

  @override
  State<_WeightDialog> createState() => _WeightDialogState();
}

class _WeightDialogState extends State<_WeightDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial.toStringAsFixed(1),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('记录体重'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: '体重', suffixText: 'kg'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, double.tryParse(_controller.text.trim())),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _WeightHeader extends StatelessWidget {
  const _WeightHeader({required this.weights, required this.profile});

  final List<WeightLog> weights;
  final Profile? profile;

  @override
  Widget build(BuildContext context) {
    final current = weights.last.weightKg;
    final first = weights.first.weightKg;
    final change = current - first;
    final goal = profile?.goalWeightKg;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          current.toStringAsFixed(1),
          style: const TextStyle(
            fontSize: AppFontSizes.s38,
            height: 1,
            fontWeight: FontWeight.w800,
            letterSpacing: -1.5,
          ),
        ),
        const Padding(
          padding: EdgeInsets.only(left: AppSpacing.s4, bottom: AppSpacing.s3),
          child: Text(
            'kg',
            style: TextStyle(
              fontSize: AppFontSizes.s11,
              color: AppColors.muted,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.s12),
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.s3),
          child: Text(
            '较首次 ${change > 0 ? '+' : ''}${change.toStringAsFixed(1)} kg',
            style: TextStyle(
              fontSize: AppFontSizes.s11,
              color: change <= 0 ? AppColors.mint : AppColors.orange,
            ),
          ),
        ),
        const Spacer(),
        if (goal != null)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.s3),
            child: Text(
              '目标 ${goal.toStringAsFixed(1)} kg',
              style: const TextStyle(
                fontSize: AppFontSizes.s11,
                color: AppColors.muted,
              ),
            ),
          ),
      ],
    );
  }
}

class _WeightChart extends StatelessWidget {
  const _WeightChart({required this.weights, required this.goalWeight});

  final List<WeightLog> weights;
  final double? goalWeight;

  @override
  Widget build(BuildContext context) {
    final values = weights.map((w) => w.weightKg).toList();
    var minY = values.reduce(math.min);
    var maxY = values.reduce(math.max);
    if (goalWeight != null) {
      minY = math.min(minY, goalWeight!);
      maxY = math.max(maxY, goalWeight!);
    }
    minY -= 1;
    maxY += 1;
    if (maxY - minY < 4) {
      final middle = (maxY + minY) / 2;
      minY = middle - 2;
      maxY = middle + 2;
    }
    final interval = math.max(1.0, ((maxY - minY) / 4).roundToDouble());
    final spots = [
      for (var i = 0; i < weights.length; i++)
        FlSpot(i.toDouble(), weights[i].weightKg),
    ];
    final goalSpots = goalWeight == null
        ? <FlSpot>[]
        : [
            FlSpot(0, goalWeight!),
            // 只有一条记录时也要画满整个宽度，否则零长度线段不显示。
            FlSpot(
              weights.length <= 1 ? 1 : (weights.length - 1).toDouble(),
              goalWeight!,
            ),
          ];

    return Padding(
      padding: const EdgeInsets.only(right: AppSpacing.s4),
      child: LineChart(
        LineChartData(
          minX: 0,
          maxX: weights.length <= 1 ? 1 : (weights.length - 1).toDouble(),
          minY: minY,
          maxY: maxY,
          clipData: const FlClipData.all(),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            horizontalInterval: interval,
            getDrawingHorizontalLine: (_) => FlLine(
              color: Colors.white.withValues(alpha: 0.07),
              strokeWidth: 1,
            ),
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
                reservedSize: 34,
                interval: interval,
                getTitlesWidget: (value, meta) => SideTitleWidget(
                  meta: meta,
                  space: 6,
                  child: Text(
                    value.round().toString(),
                    style: const TextStyle(
                      fontSize: AppFontSizes.s9,
                      color: AppColors.muted,
                    ),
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
                      style: const TextStyle(
                        fontSize: AppFontSizes.s9,
                        color: AppColors.muted,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipColor: (_) => AppColors.surface,
              getTooltipItems: (spots) => [
                for (final spot in spots)
                  LineTooltipItem(
                    '${spot.y.toStringAsFixed(1)} kg',
                    const TextStyle(
                      color: AppColors.text,
                      fontSize: AppFontSizes.s11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: true,
              curveSmoothness: 0.28,
              color: AppColors.mint,
              barWidth: 3,
              isStrokeCapRound: true,
              dotData: FlDotData(
                show: true,
                getDotPainter: (spot, percent, barData, index) =>
                    FlDotCirclePainter(
                      radius: AppRadii.r3,
                      color: AppColors.mint,
                      strokeWidth: 0,
                    ),
              ),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    AppColors.mint.withValues(alpha: 0.22),
                    AppColors.mint.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
            if (goalSpots.isNotEmpty)
              LineChartBarData(
                spots: goalSpots,
                color: AppColors.orange,
                barWidth: 1.4,
                dashArray: [5, 4],
                dotData: const FlDotData(show: false),
                belowBarData: BarAreaData(show: false),
              ),
          ],
        ),
      ),
    );
  }
}

class _DeficitChart extends StatelessWidget {
  const _DeficitChart({required this.summaries});

  final List<DaySummary> summaries;

  @override
  Widget build(BuildContext context) {
    final deficits = summaries.map((s) => s.deficit).toList();
    var maxY = math.max(200.0, deficits.reduce(math.max) + 100);
    var minY = math.min(-200.0, deficits.reduce(math.min) - 100);
    if (maxY - minY < 500) {
      maxY = minY + 500;
    }
    final interval = math.max(200.0, ((maxY - minY) / 4).roundToDouble());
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
          getDrawingHorizontalLine: (_) => FlLine(
            color: Colors.white.withValues(alpha: 0.07),
            strokeWidth: 1,
          ),
        ),
        borderData: FlBorderData(show: false),
        extraLinesData: ExtraLinesData(
          horizontalLines: [
            HorizontalLine(
              y: 0,
              color: Colors.white.withValues(alpha: 0.18),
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
              reservedSize: 36,
              interval: interval,
              getTitlesWidget: (value, meta) => SideTitleWidget(
                meta: meta,
                space: 6,
                child: Text(
                  value.round().toString(),
                  style: const TextStyle(
                    fontSize: AppFontSizes.s9,
                    color: AppColors.muted,
                  ),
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
                if (index < 0 || index >= summaries.length) {
                  return const SizedBox.shrink();
                }
                if (index % 3 != 0 && index != summaries.length - 1) {
                  return const SizedBox.shrink();
                }
                return SideTitleWidget(
                  meta: meta,
                  space: 6,
                  child: Text(
                    formatShortDate(summaries[index].day),
                    style: const TextStyle(
                      fontSize: AppFontSizes.s9,
                      color: AppColors.muted,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => AppColors.surface,
            getTooltipItem: (group, groupIndex, rod, rodIndex) {
              final summary = summaries[group.x];
              final label = summary.intake > 0
                  ? '${summary.deficit.round()} kcal'
                  : '未记录';
              return BarTooltipItem(
                label,
                const TextStyle(
                  color: AppColors.text,
                  fontSize: AppFontSizes.s10,
                  fontWeight: FontWeight.w600,
                ),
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
                  toY: summaries[i].intake > 0 ? summaries[i].deficit : 0,
                  color: summaries[i].intake <= 0
                      ? Colors.white.withValues(alpha: 0.06)
                      : summaries[i].deficit >= 0
                      ? AppColors.mint
                      : AppColors.orange,
                  width: 8,
                  borderRadius: BorderRadius.circular(AppRadii.r4),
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
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: AppSpacing.s5),
        Text(
          label,
          style: const TextStyle(
            fontSize: AppFontSizes.s9_5,
            color: AppColors.muted,
          ),
        ),
      ],
    );
  }
}
