part of '../home_screen.dart';

class _TopBar extends StatelessWidget {
  const _TopBar({required this.now, required this.dayCount});

  final DateTime now;
  final int dayCount;

  String get _greeting {
    if (now.hour < 11) return '早上好';
    if (now.hour < 14) return '中午好';
    if (now.hour < 18) return '下午好';
    return '晚上好';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(formatDateCn(now), style: t.text.caption),
              SizedBox(height: t.space.xxs),
              Text(_greeting, style: t.text.pageTitle),
            ],
          ),
        ),
        SizedBox(width: t.space.md),
        Padding(
          padding: EdgeInsets.only(bottom: t.space.xxs),
          child: AppTag(
            label: '第 $dayCount 天',
            foreground: t.accentStrong,
            background: t.accentSoft,
            icon: Icons.eco_rounded,
          ),
        ),
      ],
    );
  }
}

class _MacroCard extends StatelessWidget {
  const _MacroCard({
    required this.totals,
    required this.targets,
    required this.hasEntries,
  });

  final DayTotals totals;
  final MacroTargets targets;
  final bool hasEntries;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('营养目标', style: t.text.cardTitle),
          if (!hasEntries) ...[
            SizedBox(height: t.space.md),
            Row(
              children: [
                Expanded(
                  child: _TargetStat(
                    color: t.protein,
                    label: '蛋白质',
                    value: '${targets.proteinG.round()} g',
                  ),
                ),
                Expanded(
                  child: _TargetStat(
                    color: t.carbs,
                    label: '碳水',
                    value: '${targets.carbsG.round()} g',
                  ),
                ),
                Expanded(
                  child: _TargetStat(
                    color: t.fat,
                    label: '脂肪',
                    value: '${targets.fatG.round()} g',
                  ),
                ),
              ],
            ),
            SizedBox(height: t.space.sm),
            Text('今天还没有记录，吃下第一餐后这里会显示进度。', style: t.text.caption),
          ] else ...[
            SizedBox(height: t.space.lg),
            MacroBar(
              label: '蛋白质',
              value: totals.proteinG,
              target: targets.proteinG,
              unit: 'g',
              color: t.protein,
            ),
            MacroBar(
              label: '碳水',
              value: totals.carbsG,
              target: targets.carbsG,
              unit: 'g',
              color: t.carbs,
            ),
            MacroBar(
              label: '脂肪',
              value: totals.fatG,
              target: targets.fatG,
              unit: 'g',
              color: t.fat,
            ),
            SodiumRow(
              value: totals.sodiumMg,
              target: targets.sodiumMg.toDouble(),
            ),
          ],
        ],
      ),
    );
  }
}

class _TargetStat extends StatelessWidget {
  const _TargetStat({
    required this.color,
    required this.label,
    required this.value,
  });

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            SizedBox(width: t.space.xs),
            Text(label, style: t.text.caption),
          ],
        ),
        SizedBox(height: t.space.xxs),
        Text(value, style: t.text.number),
      ],
    );
  }
}

class _NoTargetsCard extends StatelessWidget {
  const _NoTargetsCard();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AppCard(
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: t.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.flag_rounded, size: 20, color: t.accentStrong),
          ),
          SizedBox(width: t.space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('还没有每日目标', style: t.text.bodyStrong),
                SizedBox(height: t.space.xxxs),
                Text('设置热量和宏量后，进度会更有意义。', style: t.text.caption),
              ],
            ),
          ),
          TextButton(
            onPressed: () => context.push('/settings/targets'),
            child: const Text('去设置'),
          ),
        ],
      ),
    );
  }
}
