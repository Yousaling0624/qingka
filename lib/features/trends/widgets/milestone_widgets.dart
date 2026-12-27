part of '../trends_screen.dart';

/// Goal milestones and the logging streak share one bento card. They are
/// secondary to the trend charts, so combining them trims a card of padding
/// and a gap without burying either summary.
class _GoalAndStreakCard extends StatelessWidget {
  const _GoalAndStreakCard({
    required this.progress,
    required this.streak,
    required this.now,
  });

  final WeightGoalProgress progress;
  final LogStreak streak;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _GoalMilestoneSection(progress: progress),
          SizedBox(height: t.space.md),
          Container(height: t.space.hairline, color: t.divider),
          SizedBox(height: t.space.md),
          _StreakSection(streak: streak, now: now),
        ],
      ),
    );
  }
}

class _GoalMilestoneSection extends StatelessWidget {
  const _GoalMilestoneSection({required this.progress});

  final WeightGoalProgress progress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (!progress.hasGoal) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('目标进度', style: t.text.cardTitle),
          SizedBox(height: t.space.xs),
          Text('设定目标体重并记录后，这里会显示达标里程碑', style: t.text.caption),
        ],
      );
    }

    final remaining = progress.remainingKg ?? 0;
    final summary = progress.goalReached
        ? '已达成目标体重 ${progress.goalWeightKg!.toStringAsFixed(1)} kg'
        : '距目标还差 ${remaining.toStringAsFixed(1)} kg · 已解锁 '
              '${progress.achievedCount}/${progress.milestones.length} 个节点';

    return Semantics(
      container: true,
      label: '目标进度 ${progress.percent}%',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('目标进度', style: t.text.cardTitle)),
              Text(
                '${progress.percent}%',
                style: t.text.numberSmall.copyWith(color: t.accentStrong),
              ),
            ],
          ),
          SizedBox(height: t.space.xxs),
          Text(
            summary,
            style: t.text.caption.copyWith(
              color: progress.goalReached ? t.accentStrong : null,
              fontWeight: progress.goalReached ? FontWeight.w500 : null,
            ),
          ),
          SizedBox(height: t.space.sm),
          ProgressBar(value: progress.progress, color: t.accentStrong),
          SizedBox(height: t.space.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final node in progress.milestones)
                Expanded(child: _MilestoneNodeTile(node: node)),
            ],
          ),
        ],
      ),
    );
  }
}

class _MilestoneNodeTile extends StatelessWidget {
  const _MilestoneNodeTile({required this.node});

  final WeightMilestoneNode node;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final achieved = node.achieved;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: AppSpacing.s24,
          height: AppSpacing.s24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: achieved ? t.accentStrong : t.cardMuted,
            shape: BoxShape.circle,
            border: achieved ? null : Border.all(color: t.divider, width: 1.5),
          ),
          child: Icon(
            achieved ? Icons.check_rounded : Icons.flag_outlined,
            size: AppSpacing.s14,
            color: achieved ? t.onAccent : t.textTertiary,
          ),
        ),
        SizedBox(height: t.space.xxs),
        Text(
          node.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.text.nav.copyWith(
            color: achieved ? t.textPrimary : t.textSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
        SizedBox(height: t.space.xxxs),
        Text(
          achieved
              ? formatShortDate(node.achievedAt!)
              : '${node.targetWeightKg.toStringAsFixed(1)}kg',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.text.nav.copyWith(color: t.textSecondary),
        ),
      ],
    );
  }
}

class _StreakSection extends StatelessWidget {
  const _StreakSection({required this.streak, required this.now});

  final LogStreak streak;
  final DateTime now;

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final today = startOfDay(now);
    final days = [
      for (var i = 6; i >= 0; i--)
        DateTime(today.year, today.month, today.day - i),
    ];
    final accent = t.fasting;

    return Semantics(
      container: true,
      label: '连续记录 ${streak.current} 天',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _CardGlyph(
                icon: Icons.local_fire_department_rounded,
                color: accent,
              ),
              SizedBox(width: t.space.sm),
              Expanded(child: Text('连续记录', style: t.text.cardTitle)),
              Text(
                '${streak.current}',
                style: t.text.number.copyWith(color: accent),
              ),
              SizedBox(width: t.space.xxs),
              Text('天', style: t.text.caption),
            ],
          ),
          SizedBox(height: t.space.sm),
          Row(
            children: [
              for (final day in days)
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: AppSpacing.s24,
                        height: AppSpacing.s24,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: streak.isActive(day)
                              ? t.tintOf(accent, 0.18)
                              : t.cardMuted,
                          shape: BoxShape.circle,
                        ),
                        child: streak.isActive(day)
                            ? Icon(
                                Icons.check_rounded,
                                size: AppSpacing.s14,
                                color: accent,
                              )
                            : null,
                      ),
                      SizedBox(height: t.space.xxs),
                      Text(
                        isSameDay(day, today)
                            ? '今'
                            : _weekdays[day.weekday - 1],
                        maxLines: 1,
                        style: t.text.nav.copyWith(
                          color: streak.isActive(day)
                              ? t.textPrimary
                              : t.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          SizedBox(height: t.space.sm),
          Text(
            streak.current > 0
                ? '最长连续 ${streak.longest} 天 · 记录饮食或体重都算一天'
                : '今天记录饮食或体重，开始你的连续打卡',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
          ),
        ],
      ),
    );
  }
}
