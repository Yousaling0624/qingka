part of '../trends_screen.dart';

class _PeriodReportCard extends ConsumerWidget {
  const _PeriodReportCard({
    required this.period,
    required this.onPeriodChanged,
  });

  final ReportPeriod period;
  final ValueChanged<ReportPeriod> onPeriodChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final report = ref.watch(periodReportProvider(period));
    final over = report.overLimitMeal;
    final weightChange = report.weightChangeKg;
    final weightFlat = weightChange != null && weightChange.abs() < 0.05;
    final weightValue = weightChange == null
        ? '暂无'
        : weightFlat
        ? '持平'
        : '${weightChange > 0 ? '+' : '-'}'
              '${weightChange.abs().toStringAsFixed(1)}';
    final weightColor = weightChange == null || weightFlat
        ? t.textSecondary
        : weightChange > 0
        ? t.warningStrong
        : t.accentStrong;
    final proteinTarget = report.proteinTargetG;
    final proteinMetAll =
        proteinTarget != null &&
        report.loggedDays > 0 &&
        report.proteinMetDays == report.loggedDays;
    final hasMealEvaluation =
        report.hasMealData && report.calorieTarget != null;
    final mealValue = over?.label ?? (hasMealEvaluation ? '未超标' : '暂无');

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _CardGlyph(icon: Icons.summarize_rounded, color: t.accentStrong),
              SizedBox(width: t.space.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('周期总结', style: t.text.cardTitle),
                    SizedBox(height: t.space.xxxs),
                    Text(
                      '${period.title} · ${report.dateRangeLabel} · '
                      '已记录 ${report.loggedDays}/${report.elapsedDays} 天',
                      style: t.text.caption,
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.md),
          AppSegmentedControl<ReportPeriod>(
            values: ReportPeriod.values,
            selected: period,
            labelOf: (value) => value == ReportPeriod.week ? '周报' : '月报',
            onChanged: onPeriodChanged,
          ),
          SizedBox(height: t.space.md),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(t.space.md),
            decoration: BoxDecoration(
              color: t.accentSoft,
              borderRadius: BorderRadius.circular(t.radii.nested),
            ),
            child: Text(
              report.conclusion,
              style: t.text.body.copyWith(height: 1.45),
            ),
          ),
          SizedBox(height: t.space.md),
          _ReportMetricRow(
            children: [
              _ReportMetricTile(
                label: '平均缺口',
                value: report.avgDeficit == null
                    ? '暂无'
                    : '${report.avgDeficit!.round()}',
                unit: report.avgDeficit == null ? null : 'kcal/天',
                hint: report.avgDeficit == null
                    ? '记录后显示'
                    : report.plannedDeficit > 0
                    ? '计划 ${report.plannedDeficit.round()} kcal'
                    : '实际缺口',
                color: report.avgDeficit == null
                    ? t.textSecondary
                    : report.avgDeficit! >= 0
                    ? t.accentStrong
                    : t.warningStrong,
              ),
              _ReportMetricTile(
                label: '体重变化',
                value: weightValue,
                unit: weightChange == null || weightFlat ? null : 'kg',
                hint: weightChange == null
                    ? '记录称重后显示'
                    : report.weightDays > 0
                    ? '${report.weightDays} 天内变化'
                    : '周期内变化',
                color: weightColor,
              ),
            ],
          ),
          SizedBox(height: t.space.sm),
          _ReportMetricRow(
            children: [
              _ReportMetricTile(
                label: '蛋白质达标',
                value: proteinTarget == null
                    ? '未设'
                    : '${report.proteinMetDays}',
                unit: proteinTarget == null ? null : '/ ${report.loggedDays} 天',
                hint: proteinTarget == null
                    ? '可在目标页设置'
                    : '目标 ${proteinTarget.round()} g/天',
                color: proteinTarget == null
                    ? t.textSecondary
                    : proteinMetAll
                    ? t.accentStrong
                    : t.protein,
              ),
              _ReportMetricTile(
                label: '最容易超标的一餐',
                value: mealValue,
                hint: over != null
                    ? '${over.overLimitDays}/${over.loggedDays} 天超标 · '
                          '平均多 ${over.avgExcess.round()} kcal'
                    : report.hasMealData && report.calorieTarget != null
                    ? '各餐在目标分配内'
                    : '记录一餐后显示',
                color: over != null ? t.warningStrong : t.textSecondary,
              ),
            ],
          ),
          if (report.hasMealData && report.calorieTarget != null) ...[
            SizedBox(height: t.space.xs),
            Text(
              '超标按每日热量目标分配判断：早 25% · 午 35% · 晚 30% · 加餐 10%',
              style: t.text.caption,
            ),
          ],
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
                    Text('下阶段建议', style: t.text.captionStrong),
                  ],
                ),
                SizedBox(height: t.space.xs),
                for (final suggestion in report.suggestions)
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
        ],
      ),
    );
  }
}

class _ReportMetricRow extends StatelessWidget {
  const _ReportMetricRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(width: t.space.sm),
            Expanded(child: children[i]),
          ],
        ],
      ),
    );
  }
}

class _ReportMetricTile extends StatelessWidget {
  const _ReportMetricTile({
    required this.label,
    required this.value,
    required this.hint,
    required this.color,
    this.unit,
  });

  final String label;
  final String value;
  final String? unit;
  final String hint;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: EdgeInsets.all(t.space.md),
      decoration: BoxDecoration(
        color: t.cardMuted,
        borderRadius: BorderRadius.circular(t.radii.small),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
          ),
          SizedBox(height: t.space.xxs),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  value,
                  maxLines: 1,
                  style: t.text.cardTitle.copyWith(color: color),
                ),
                if (unit != null) ...[
                  SizedBox(width: t.space.xxs),
                  Text(unit!, style: t.text.caption),
                ],
              ],
            ),
          ),
          SizedBox(height: t.space.xxs),
          Text(
            hint,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
          ),
        ],
      ),
    );
  }
}
