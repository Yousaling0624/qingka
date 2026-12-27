part of '../trends_screen.dart';

class _DeficitTrendCard extends StatelessWidget {
  const _DeficitTrendCard({
    required this.summaries,
    required this.averageDeficit,
    required this.averageBurn,
    required this.rangeDays,
    required this.plannedDeficit,
  });

  final List<DaySummary> summaries;
  final double? averageDeficit;
  final double? averageBurn;
  final int rangeDays;
  final double plannedDeficit;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final logged = summaries.where((summary) => summary.isLogged).toList();
    final hasData = logged.isNotEmpty;
    final deficit = averageDeficit;
    final burn = averageBurn;
    final hasPlan = plannedDeficit > 0;
    final stackedHeader = MediaQuery.textScalerOf(context).scale(1) > 1.25;
    final burnLabel = burn == null
        ? null
        : Text('日均消耗 ${burn.round()} kcal', style: t.text.caption);

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (stackedHeader)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('每日热量缺口', style: t.text.cardTitle),
                if (burnLabel != null) ...[
                  SizedBox(height: t.space.xxs),
                  burnLabel,
                ],
              ],
            )
          else
            Row(
              children: [
                Expanded(child: Text('每日热量缺口', style: t.text.cardTitle)),
                ?burnLabel,
              ],
            ),
          if (!hasData) ...[
            SizedBox(height: t.space.md),
            const _DeficitPlaceholder(),
            SizedBox(height: t.space.sm),
            Text('记录饮食后这里会出现柱子', style: t.text.caption),
          ] else ...[
            SizedBox(height: t.space.xxs),
            Text(
              hasPlan ? '实际缺口 = 消耗 − 摄入；虚线为计划缺口' : '实际缺口 = 消耗 − 摄入',
              style: t.text.caption,
            ),
            SizedBox(height: t.space.lg),
            Semantics(
              label: '每日热量缺口柱状图，近 $rangeDays 天',
              child: SizedBox(
                height: 140,
                width: double.infinity,
                child: CustomPaint(
                  painter: _DeficitBarPainter(
                    values: [
                      for (final summary in summaries)
                        summary.isLogged ? summary.deficit : null,
                    ],
                    plannedDeficit: plannedDeficit,
                    positive: t.accent,
                    negative: t.warning,
                    zero: t.track,
                    missing: t.textTertiary,
                    baseline: t.divider,
                    planned: t.textSecondary,
                    barWidth: t.space.sm,
                    radius: t.radii.dot,
                  ),
                ),
              ),
            ),
            SizedBox(height: t.space.xs),
            Row(
              children: [
                Text(
                  formatShortDate(summaries.first.day),
                  style: t.text.nav.copyWith(color: t.textSecondary),
                ),
                const Spacer(),
                Text(
                  formatShortDate(summaries.last.day),
                  style: t.text.nav.copyWith(color: t.textSecondary),
                ),
              ],
            ),
            SizedBox(height: t.space.sm),
            Text(
              deficit == null
                  ? '暂无平均缺口'
                  : '${logged.length} 天有记录 · 日均实际缺口 ${formatSigned(deficit)} kcal'
                        '${hasPlan ? ' · 计划 ${plannedDeficit.round()}' : ''}',
              style: t.text.caption.copyWith(
                color: deficit == null
                    ? t.textSecondary
                    : deficit >= 0
                    ? t.accentStrong
                    : t.warningStrong,
              ),
            ),
            SizedBox(height: t.space.sm),
            Wrap(
              spacing: t.space.lg,
              runSpacing: t.space.xs,
              children: [
                _LegendDot(color: t.accent, label: '实际缺口'),
                _LegendDot(color: t.warning, label: '摄入超出'),
                if (hasPlan)
                  _LegendDot(
                    color: t.textSecondary,
                    label: '计划 ${plannedDeficit.round()}',
                  ),
                _LegendDot(color: t.textTertiary, label: '未记录'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _DeficitPlaceholder extends StatelessWidget {
  const _DeficitPlaceholder();

  static const _heights = [18.0, 30.0, 14.0, 26.0, 22.0, 34.0, 16.0];

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SizedBox(
      height: 36,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final height in _heights)
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: t.space.xxs),
                child: Container(
                  height: height,
                  decoration: BoxDecoration(
                    color: t.track,
                    borderRadius: BorderRadius.circular(t.radii.dot),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DeficitBarPainter extends CustomPainter {
  const _DeficitBarPainter({
    required this.values,
    required this.plannedDeficit,
    required this.positive,
    required this.negative,
    required this.zero,
    required this.missing,
    required this.baseline,
    required this.planned,
    required this.barWidth,
    required this.radius,
  });

  final List<double?> values;
  final double plannedDeficit;
  final Color positive;
  final Color negative;
  final Color zero;
  final Color missing;
  final Color baseline;
  final Color planned;
  final double barWidth;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;

    final mid = size.height / 2;
    var hasPositive = false;
    var hasNegative = false;
    var maxAbs = 200.0;
    for (final value in values) {
      if (value == null) continue;
      if (value > 0) hasPositive = true;
      if (value < 0) hasNegative = true;
      maxAbs = math.max(maxAbs, value.abs());
    }
    if (plannedDeficit > 0) {
      hasPositive = true;
      maxAbs = math.max(maxAbs, plannedDeficit);
    }

    final baselineY = hasPositive && !hasNegative
        ? size.height - 2
        : hasNegative && !hasPositive
        ? 2.0
        : mid;
    canvas.drawRect(
      Rect.fromLTWH(0, baselineY - 0.5, size.width, 1),
      Paint()..color = baseline,
    );

    final slot = size.width / values.length;
    final width = math.min(barWidth, slot * 0.62);
    final corner = Radius.circular(math.min(radius, width / 2));
    final maxUp = math.max(0.0, baselineY - 4);
    final maxDown = math.max(0.0, size.height - baselineY - 4);

    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      final left = slot * i + (slot - width) / 2;
      if (value == null) {
        _drawStub(canvas, baselineY, left, width, corner, missing);
        continue;
      }
      if (value == 0) {
        _drawStub(canvas, baselineY, left, width, corner, zero);
        continue;
      }
      final ratio = value.abs() / maxAbs;
      final barHeight = math.max(3.0, (value > 0 ? maxUp : maxDown) * ratio);
      final rect = value > 0
          ? Rect.fromLTWH(left, baselineY - barHeight, width, barHeight)
          : Rect.fromLTWH(left, baselineY, width, barHeight);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, corner),
        Paint()..color = value > 0 ? positive : negative,
      );
    }

    if (plannedDeficit > 0) {
      final ratio = plannedDeficit / maxAbs;
      final y = (baselineY - maxUp * ratio).clamp(1.0, size.height - 1);
      _drawDashedLine(canvas, size.width, y);
    }
  }

  void _drawDashedLine(Canvas canvas, double width, double y) {
    final paint = Paint()
      ..color = planned
      ..strokeWidth = 1;
    const dash = 4.0;
    const gap = 4.0;
    var x = 0.0;
    while (x < width) {
      canvas.drawLine(
        Offset(x, y),
        Offset(math.min(x + dash, width), y),
        paint,
      );
      x += dash + gap;
    }
  }

  void _drawStub(
    Canvas canvas,
    double baseline,
    double left,
    double width,
    Radius corner,
    Color color,
  ) {
    final rect = Rect.fromLTWH(left, baseline - 1, width, 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, corner),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _DeficitBarPainter old) =>
      old.values != values ||
      old.plannedDeficit != plannedDeficit ||
      old.positive != positive ||
      old.negative != negative ||
      old.zero != zero ||
      old.missing != missing ||
      old.baseline != baseline ||
      old.planned != planned ||
      old.barWidth != barWidth ||
      old.radius != radius;
}
