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

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppMetrics.halfCardHeight),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _AverageHalfCard(
                icon: Icons.restaurant_rounded,
                accent: t.carbs,
                valueColor: t.textPrimary,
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
                valueColor: deficitColor,
                label: '平均实际缺口',
                value: deficit,
                unit: 'kcal',
                hint: deficitHint,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AverageHalfCard extends StatelessWidget {
  const _AverageHalfCard({
    required this.icon,
    required this.accent,
    required this.valueColor,
    required this.label,
    required this.value,
    required this.unit,
    required this.hint,
  });

  final IconData icon;
  final Color accent;
  final Color valueColor;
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
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _CardGlyph(icon: icon, color: accent),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              StatBlock(
                label: label,
                value: amount == null ? '—' : '${amount.round()}',
                unit: amount == null ? null : unit,
                color: amount == null ? t.textSecondary : valueColor,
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

class _TrendAdviceCard extends ConsumerWidget {
  const _TrendAdviceCard({required this.rangeDays});

  final int rangeDays;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final state = ref.watch(trendAdviceProvider(rangeDays));
    final advice = state.advice;
    final fromAi = advice.fromAi;

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: AppMetrics.iconTileSize,
                height: AppMetrics.iconTileSize,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.accentSoft,
                  borderRadius: BorderRadius.circular(t.radii.iconTile),
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: AppMetrics.iconGlyphSize,
                  color: t.accentStrong,
                ),
              ),
              SizedBox(width: t.space.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text('AI 建议', style: t.text.cardTitle)),
                        AppTag(
                          label: fromAi ? 'AI 生成' : '本地建议',
                          foreground: fromAi ? t.accentStrong : t.textSecondary,
                          background: fromAi ? t.accentSoft : t.cardMuted,
                        ),
                      ],
                    ),
                    SizedBox(height: t.space.xxxs),
                    Text('基于近 $rangeDays 天的记录', style: t.text.caption),
                  ],
                ),
              ),
              SizedBox(width: t.space.xxs),
              if (state.loading)
                SizedBox(
                  width: 30,
                  height: 30,
                  child: Padding(
                    padding: EdgeInsets.all(t.space.xs),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: t.accentStrong,
                    ),
                  ),
                )
              else
                AppIconButton(
                  icon: Icons.refresh_rounded,
                  tooltip: '重新生成建议',
                  size: 30,
                  iconSize: 17,
                  color: t.textSecondary,
                  onTap: () => ref
                      .read(trendAdviceProvider(rangeDays).notifier)
                      .refresh(),
                ),
            ],
          ),
          SizedBox(height: t.space.md),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(t.space.md),
            decoration: BoxDecoration(
              color: t.accentSoft,
              borderRadius: BorderRadius.circular(t.radii.nested),
            ),
            child: _AdviceSection(
              icon: Icons.favorite_rounded,
              color: t.accentStrong,
              label: '鼓励',
              text: advice.encouragement,
            ),
          ),
          SizedBox(height: t.space.md),
          _AdviceSection(
            icon: Icons.visibility_rounded,
            color: t.protein,
            label: '观察',
            text: advice.observation,
          ),
          SizedBox(height: t.space.md),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(t.space.md),
            decoration: BoxDecoration(
              color: t.cardMuted,
              borderRadius: BorderRadius.circular(t.radii.nested),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.tune_rounded, size: 16, color: t.carbs),
                    SizedBox(width: t.space.xxs),
                    Text('调整建议', style: t.text.captionStrong),
                  ],
                ),
                SizedBox(height: t.space.xs),
                for (final suggestion in advice.suggestions)
                  Padding(
                    padding: EdgeInsets.only(bottom: t.space.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          margin: EdgeInsets.only(top: t.space.xs),
                          width: t.space.xs,
                          height: t.space.xs,
                          decoration: BoxDecoration(
                            color: t.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                        SizedBox(width: t.space.sm),
                        Expanded(
                          child: Text(
                            suggestion,
                            style: t.text.body.copyWith(height: 1.45),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (state.error != null) ...[
            SizedBox(height: t.space.xs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: t.warningStrong,
                ),
                SizedBox(width: t.space.xxs),
                Expanded(
                  child: Text(
                    state.error!,
                    style: t.text.caption.copyWith(color: t.warningStrong),
                  ),
                ),
              ],
            ),
          ],
          SizedBox(height: t.space.md),
          PillButton(
            label: '去调整计划',
            icon: Icons.tune_rounded,
            style: PillButtonStyle.secondary,
            expand: true,
            onPressed: () => context.push('/settings/targets'),
          ),
        ],
      ),
    );
  }
}

class _AdviceSection extends StatelessWidget {
  const _AdviceSection({
    required this.icon,
    required this.color,
    required this.label,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: color),
            SizedBox(width: t.space.xxs),
            Text(label, style: t.text.captionStrong),
          ],
        ),
        SizedBox(height: t.space.xxs),
        Text(text, style: t.text.body.copyWith(height: 1.45)),
      ],
    );
  }
}
