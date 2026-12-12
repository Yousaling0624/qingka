part of '../trends_screen.dart';

class _DeficitTrendCard extends StatelessWidget {
  const _DeficitTrendCard({
    required this.summaries,
    required this.averageDeficit,
    required this.averageBurn,
    required this.rangeDays,
  });

  final List<DaySummary> summaries;
  final double? averageDeficit;
  final double? averageBurn;
  final int rangeDays;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final logged = summaries.where((summary) => summary.intake > 0).toList();
    final hasData = logged.isNotEmpty;
    final deficit = averageDeficit;
    final burn = averageBurn;

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('每日热量缺口', style: t.text.cardTitle)),
              if (burn != null)
                Text('日均消耗 ${burn.round()} kcal', style: t.text.caption),
            ],
          ),
          if (!hasData) ...[
            SizedBox(height: t.space.md),
            const _DeficitPlaceholder(),
            SizedBox(height: t.space.sm),
            Text('记录饮食后这里会出现柱子', style: t.text.caption),
          ] else ...[
            SizedBox(height: t.space.xxs),
            Text('缺口为正，超出为负', style: t.text.caption),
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
                        summary.intake > 0 ? summary.deficit : null,
                    ],
                    positive: t.accent,
                    negative: t.warning,
                    zero: t.track,
                    missing: t.divider,
                    baseline: t.divider,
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
                  : '${logged.length} 天有记录 · 日均缺口 ${formatSigned(deficit)} kcal',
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
    required this.positive,
    required this.negative,
    required this.zero,
    required this.missing,
    required this.baseline,
    required this.barWidth,
    required this.radius,
  });

  final List<double?> values;
  final Color positive;
  final Color negative;
  final Color zero;
  final Color missing;
  final Color baseline;
  final double barWidth;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;

    final mid = size.height / 2;
    canvas.drawRect(
      Rect.fromLTWH(0, mid - 0.5, size.width, 1),
      Paint()..color = baseline,
    );

    var maxAbs = 200.0;
    for (final value in values) {
      if (value != null) maxAbs = math.max(maxAbs, value.abs());
    }

    final slot = size.width / values.length;
    final width = math.min(barWidth, slot * 0.62);
    final corner = Radius.circular(math.min(radius, width / 2));
    final maxBar = math.max(0.0, mid - 4);

    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      final left = slot * i + (slot - width) / 2;
      if (value == null) {
        _drawStub(canvas, mid, left, width, corner, missing);
        continue;
      }
      if (value == 0) {
        _drawStub(canvas, mid, left, width, corner, zero);
        continue;
      }
      final ratio = value.abs() / maxAbs;
      final barHeight = math.max(3.0, maxBar * ratio);
      final rect = value > 0
          ? Rect.fromLTWH(left, mid - barHeight, width, barHeight)
          : Rect.fromLTWH(left, mid, width, barHeight);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, corner),
        Paint()..color = value > 0 ? positive : negative,
      );
    }
  }

  void _drawStub(
    Canvas canvas,
    double mid,
    double left,
    double width,
    Radius corner,
    Color color,
  ) {
    final rect = Rect.fromLTWH(left, mid - 1, width, 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, corner),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _DeficitBarPainter old) =>
      old.values != values ||
      old.positive != positive ||
      old.negative != negative ||
      old.zero != zero ||
      old.missing != missing ||
      old.baseline != baseline ||
      old.barWidth != barWidth ||
      old.radius != radius;
}
