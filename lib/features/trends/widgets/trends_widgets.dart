part of '../trends_screen.dart';

class _AverageRow extends StatelessWidget {
  const _AverageRow({
    required this.averageIntake,
    required this.averageDeficit,
    required this.rangeDays,
    required this.plannedDeficit,
  });

  final double? averageIntake;
  final double? averageDeficit;
  final int rangeDays;
  final double plannedDeficit;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final deficit = averageDeficit;
    final deficitColor = deficit == null
        ? t.textSecondary
        : deficit >= 0
        ? t.accentStrong
        : t.warningStrong;
    final deficitHint = deficit == null
        ? '记录后显示'
        : plannedDeficit > 0
        ? deficit >= plannedDeficit
              ? '达到计划缺口'
              : deficit >= 0
              ? '低于计划缺口'
              : '摄入超出消耗'
        : deficit >= 0
        ? '实际缺口'
        : '摄入超出消耗';

    return SizedBox(
      height: AppMetrics.halfCardHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _AverageHalfCard(
              icon: Icons.restaurant_rounded,
              accent: t.carbs,
              label: '平均摄入',
              value: averageIntake,
              unit: 'kcal',
              hint: averageIntake == null ? '记录后显示' : '近 $rangeDays 天',
            ),
          ),
          SizedBox(width: t.space.gap),
          Expanded(
            child: _AverageHalfCard(
              icon: Icons.trending_down_rounded,
              accent: deficitColor,
              label: '平均实际缺口',
              value: deficit,
              unit: 'kcal',
              hint: deficitHint,
            ),
          ),
        ],
      ),
    );
  }
}

class _AverageHalfCard extends StatelessWidget {
  const _AverageHalfCard({
    required this.icon,
    required this.accent,
    required this.label,
    required this.value,
    required this.unit,
    required this.hint,
  });

  final IconData icon;
  final Color accent;
  final String label;
  final double? value;
  final String unit;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final amount = value;
    return HalfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardGlyph(icon: icon, color: accent),
          const Spacer(),
          StatBlock(
            label: label,
            value: amount == null ? '—' : '${amount.round()}',
            unit: amount == null ? null : unit,
            color: amount == null ? t.textSecondary : accent,
            valueStyle: t.text.number,
          ),
          SizedBox(height: t.space.xxs),
          Text(
            hint,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
          ),
        ],
      ),
    );
  }
}

class _CardGlyph extends StatelessWidget {
  const _CardGlyph({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      width: AppMetrics.iconTileSize,
      height: AppMetrics.iconTileSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.tintOf(color),
        borderRadius: BorderRadius.circular(t.radii.iconTile),
      ),
      child: Icon(icon, size: AppMetrics.iconGlyphSize, color: color),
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
          width: t.space.xs,
          height: t.space.xs,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        SizedBox(width: t.space.xs),
        Text(label, style: t.text.caption),
      ],
    );
  }
}
