part of '../trends_screen.dart';

class _WeightTrendCard extends StatelessWidget {
  const _WeightTrendCard({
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

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('体重趋势', style: t.text.cardTitle)),
              if (hasChart)
                PillButton(
                  label: '记录',
                  icon: Icons.add_rounded,
                  height: 32,
                  onPressed: onAddWeight,
                ),
            ],
          ),
          if (weights.isEmpty) ...[
            SizedBox(height: t.space.sm),
            EmptyHint(
              icon: Icons.monitor_weight_outlined,
              title: '还没有体重记录',
              message: '记录第一次体重，趋势会从这里开始。',
              action: PillButton(
                label: '记录体重',
                style: PillButtonStyle.primary,
                onPressed: onAddWeight,
              ),
            ),
          ] else ...[
            SizedBox(height: t.space.md),
            _WeightSummary(weights: weights, goalWeight: goalWeight),
            if (!hasChart) ...[
              SizedBox(height: t.space.md),
              Row(
                children: [
                  Expanded(child: Text('再记录一次，就能看到曲线', style: t.text.caption)),
                  PillButton(label: '记录体重', height: 32, onPressed: onAddWeight),
                ],
              ),
            ] else ...[
              SizedBox(height: t.space.lg),
              _WeightChart(weights: weights),
            ],
          ],
        ],
      ),
    );
  }
}

class _WeightSummary extends StatelessWidget {
  const _WeightSummary({required this.weights, required this.goalWeight});

  final List<WeightLog> weights;
  final double? goalWeight;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final current = weights.last.weightKg;
    final goal = goalWeight;
    final change = weights.length > 1
        ? weights.last.weightKg - weights.first.weightKg
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(current.toStringAsFixed(1), style: t.text.numberLarge),
                SizedBox(width: t.space.xs),
                Text('kg', style: t.text.unit),
              ],
            ),
            SizedBox(width: t.space.md),
            Expanded(
              child: Text(
                goal == null ? '未设目标' : '目标 ${goal.toStringAsFixed(1)} kg',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: t.text.caption,
              ),
            ),
          ],
        ),
        if (change != null) ...[
          SizedBox(height: t.space.xxs),
          Text(
            '较首次 ${change > 0 ? '+' : ''}${change.toStringAsFixed(1)} kg',
            style: t.text.caption.copyWith(
              color: change <= 0 ? t.accentStrong : t.warningStrong,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );
  }
}

class _WeightChart extends StatefulWidget {
  const _WeightChart({required this.weights});

  final List<WeightLog> weights;

  @override
  State<_WeightChart> createState() => _WeightChartState();
}

class _WeightChartState extends State<_WeightChart> {
  int? _selectedIndex;

  int? get _safeIndex {
    final index = _selectedIndex;
    if (index == null || index < 0 || index >= widget.weights.length) {
      return null;
    }
    return index;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final weights = widget.weights;
    final selectedIndex = _safeIndex;
    final selected = selectedIndex == null ? null : weights[selectedIndex];
    final minY = weights.map((weight) => weight.weightKg).reduce(math.min) - 2;
    final maxY = weights.map((weight) => weight.weightKg).reduce(math.max) + 2;
    final range = maxY - minY;
    final interval = range <= 4.5 ? 1.0 : (range / 4).ceilToDouble();
    final spots = [
      for (var i = 0; i < weights.length; i++)
        FlSpot(i.toDouble(), weights[i].weightKg),
    ];
    final crosshair = t.accent.withValues(alpha: 0.35);

    return Semantics(
      label: '体重趋势折线图，共 ${weights.length} 次记录',
      child: SizedBox(
        height: 200,
        width: double.infinity,
        child: LineChart(
          key: ValueKey<int>(weights.length),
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
            extraLinesData: ExtraLinesData(
              horizontalLines: [
                if (selected != null)
                  HorizontalLine(
                    y: selected.weightKg,
                    color: crosshair,
                    strokeWidth: 1,
                    dashArray: const [4, 4],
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
                    space: t.space.xs,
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
                    final every = weights.length > 14
                        ? 7
                        : weights.length > 5
                        ? 2
                        : 1;
                    if (index % every != 0 && index != weights.length - 1) {
                      return const SizedBox.shrink();
                    }
                    return SideTitleWidget(
                      meta: meta,
                      space: t.space.xs,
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
              touchSpotThreshold: double.infinity,
              touchCallback: _onTouch,
              getTouchedSpotIndicator: (barData, spotIndexes) => [
                for (final _ in spotIndexes)
                  TouchedSpotIndicatorData(
                    FlLine(
                      color: crosshair,
                      strokeWidth: 1,
                      dashArray: const [4, 4],
                    ),
                    FlDotData(
                      show: true,
                      getDotPainter: (spot, percent, barData, index) =>
                          FlDotCirclePainter(
                            radius: 5,
                            color: t.accentStrong,
                            strokeWidth: 2,
                            strokeColor: t.card,
                          ),
                    ),
                  ),
              ],
              getTouchLineStart: (barData, spotIndex) => -double.infinity,
              getTouchLineEnd: (barData, spotIndex) => double.infinity,
              touchTooltipData: LineTouchTooltipData(
                getTooltipColor: (_) => t.card,
                tooltipBorderRadius: BorderRadius.circular(t.radii.small),
                tooltipPadding: EdgeInsets.symmetric(
                  horizontal: t.space.md,
                  vertical: t.space.sm,
                ),
                maxContentWidth: 180,
                fitInsideHorizontally: true,
                fitInsideVertically: true,
                getTooltipItems: (touchedSpots) => [
                  for (final spot in touchedSpots)
                    LineTooltipItem(
                      '${formatShortDate(weights[spot.spotIndex].loggedAt)}\n',
                      t.text.captionStrong.copyWith(color: t.textSecondary),
                      children: [
                        TextSpan(
                          text: '${spot.y.toStringAsFixed(1)} kg',
                          style: t.text.numberSmall.copyWith(
                            color: t.textPrimary,
                          ),
                        ),
                      ],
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
            ],
          ),
        ),
      ),
    );
  }

  void _onTouch(FlTouchEvent event, LineTouchResponse? response) {
    final touched = response?.lineBarSpots;
    final index = touched == null || touched.isEmpty
        ? null
        : touched.first.spotIndex;
    final interactive = event.isInterestedForInteractions && index != null;
    if (!interactive) {
      if (_selectedIndex != null) {
        setState(() => _selectedIndex = null);
      }
      return;
    }
    if (index != _selectedIndex) {
      if (_isSelectionEvent(event)) AppMotion.selectionHaptic();
      setState(() => _selectedIndex = index);
    }
  }

  bool _isSelectionEvent(FlTouchEvent event) =>
      event is FlLongPressStart ||
      event is FlLongPressMoveUpdate ||
      event is FlPanStartEvent ||
      event is FlPanUpdateEvent;
}
