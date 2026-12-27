part of '../trends_screen.dart';

({double min, double max, double interval}) _weightScale(
  Iterable<double> values, {
  int targetTicks = 4,
  double minimumInterval = 0,
}) {
  final low = values.reduce(math.min);
  final high = values.reduce(math.max);
  final pad = math.max(0.5, (high - low) * 0.12);
  final paddedSpan = high - low + pad * 2;
  final rawInterval = paddedSpan / targetTicks;
  final exponent = (math.log(rawInterval) / math.ln10).floor();
  final magnitude = math.pow(10, exponent).toDouble();
  final fraction = rawInterval / magnitude;
  final niceFraction = fraction < 1.5
      ? 1.0
      : fraction < 3.0
      ? 2.0
      : fraction < 7.0
      ? 5.0
      : 10.0;
  final interval = math.max(niceFraction * magnitude, minimumInterval);
  final min = ((low - pad) / interval).floorToDouble() * interval;
  final max = ((high + pad) / interval).ceilToDouble() * interval;
  return (min: min, max: max, interval: interval);
}

class _WeightTrendCard extends StatelessWidget {
  const _WeightTrendCard({
    required this.weights,
    required this.projection,
    required this.goalWeight,
    required this.onAddWeight,
  });

  final List<WeightLog> weights;
  final WeightProjection projection;
  final double? goalWeight;
  final VoidCallback onAddWeight;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasChart = weights.length >= 2;
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.25;

    if (weights.isEmpty) {
      return BentoCard(
        padding: EdgeInsets.fromLTRB(
          t.space.card,
          t.space.sm,
          t.space.sm,
          t.space.sm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('体重趋势', style: t.text.cardTitle)),
                TextButton(onPressed: onAddWeight, child: const Text('记录体重')),
              ],
            ),
            SizedBox(height: t.space.xxs),
            Padding(
              padding: EdgeInsets.only(left: t.space.xxs),
              child: Text('还没有体重记录', style: t.text.caption),
            ),
          ],
        ),
      );
    }

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('体重趋势', style: t.text.cardTitle)),
              TextButton(onPressed: onAddWeight, child: const Text('记录体重')),
            ],
          ),
          SizedBox(height: t.space.sm),
          _WeightSummary(
            weights: weights,
            projection: projection,
            goalWeight: goalWeight,
          ),
          if (hasChart) ...[
            SizedBox(height: largeText ? t.space.xl : t.space.lg),
            _WeightChart(weights: weights),
          ],
        ],
      ),
    );
  }
}

class _WeightSummary extends StatelessWidget {
  const _WeightSummary({
    required this.weights,
    required this.projection,
    required this.goalWeight,
  });

  final List<WeightLog> weights;
  final WeightProjection projection;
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
        if (_projectionLine(t) case final line?) ...[
          SizedBox(height: t.space.xxs),
          Text(
            line.$1,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption.copyWith(
              color: line.$2,
              fontWeight: line.$3 ? FontWeight.w500 : null,
            ),
          ),
        ],
      ],
    );
  }

  (String, Color, bool)? _projectionLine(AppTokens t) {
    final goal = goalWeight;
    if (goal == null) return null;
    if (projection.achieved) {
      return ('已达到目标体重', t.accentStrong, true);
    }
    final rate = projection.weeklyRateKg;
    if (projection.directionMismatch && rate != null) {
      return (
        '近 14 天 ${formatWeeklyRate(rate)} kg/周 · 与目标方向相反',
        t.warningStrong,
        true,
      );
    }
    final estimated = projection.estimatedDate;
    if (rate != null && estimated != null) {
      return (
        '近 14 天 ${formatWeeklyRate(rate)} kg/周 · 预计 '
            '${estimated.month}月${estimated.day}日 达到目标',
        t.textSecondary,
        true,
      );
    }
    return ('多记录几次体重，可估算达成时间', t.textSecondary, false);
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
    final textScale = MediaQuery.textScalerOf(context)
        .scale(1)
        .clamp(1.0, 1.5)
        .toDouble();
    final scale = _weightScale(
      weights.map((weight) => weight.weightKg),
      targetTicks: textScale > 1.25 ? 3 : 4,
      minimumInterval: textScale > 1.25 ? 1 : 0,
    );
    final minY = scale.min;
    final maxY = scale.max;
    final interval = scale.interval;
    final spots = [
      for (var i = 0; i < weights.length; i++)
        FlSpot(i.toDouble(), weights[i].weightKg),
    ];
    final crosshair = t.accent.withValues(alpha: 0.35);

    return Semantics(
      label: '体重趋势折线图，共 ${weights.length} 次记录',
      child: SizedBox(
        height: 200 + (textScale - 1) * 40,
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
                  reservedSize: 38 + (textScale - 1) * 40,
                  interval: interval,
                  getTitlesWidget: (value, meta) => SideTitleWidget(
                    meta: meta,
                    space: t.space.xs,
                    child: Text(
                      interval == interval.roundToDouble()
                          ? value.round().toString()
                          : value.toStringAsFixed(1),
                      maxLines: 1,
                      softWrap: false,
                      style: t.text.caption,
                    ),
                  ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 24 + (textScale - 1) * 24,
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
                        maxLines: 1,
                        softWrap: false,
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
