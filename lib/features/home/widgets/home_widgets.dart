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
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                formatDateCn(now),
                style: const TextStyle(
                  fontSize: AppFontSizes.s11,
                  color: AppColors.muted,
                  letterSpacing: 0.3,
                ),
              ),
              const SizedBox(height: AppSpacing.s3),
              Text(
                '$_greeting，轻一点',
                style: const TextStyle(
                  fontSize: AppFontSizes.s25,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.7,
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.s11,
            vertical: AppSpacing.s7,
          ),
          decoration: BoxDecoration(
            color: AppColors.mint.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(AppRadii.r99),
            border: Border.all(color: AppColors.mint.withValues(alpha: 0.24)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.eco_rounded, size: 14, color: AppColors.mint),
              const SizedBox(width: AppSpacing.s5),
              Text(
                '第 $dayCount 天',
                style: const TextStyle(
                  fontSize: AppFontSizes.s11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.mint,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.bmr,
    required this.activeCalories,
    required this.burn,
    required this.deficit,
    required this.intake,
    required this.remaining,
    required this.progress,
    required this.health,
    required this.loading,
  });

  final double bmr;
  final double activeCalories;
  final double burn;
  final double deficit;
  final double intake;
  final double remaining;
  final double progress;
  final HealthSummary health;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final positive = deficit >= 0;
    final accent = positive ? AppColors.mint : AppColors.orange;
    return GlassCard(
      radius: AppRadii.r30,
      tint: accent,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s18,
        AppSpacing.s16,
        AppSpacing.s18,
        AppSpacing.s18,
      ),
      child: Column(
        children: [
          Row(
            children: [
              const Text(
                '今日热量缺口',
                style: TextStyle(
                  fontSize: AppFontSizes.s13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
              const Spacer(),
              _SourcePill(
                source: health.source,
                stale: health.stale,
                loading: loading,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s10),
          DeficitRing(
            size: 198,
            progress: progress,
            color: accent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  positive ? '缺口' : '超出',
                  style: const TextStyle(
                    fontSize: AppFontSizes.s11,
                    color: AppColors.muted,
                    letterSpacing: 1,
                  ),
                ),
                SizedBox(
                  width: 132,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${(positive ? deficit : -deficit).round()}',
                      style: TextStyle(
                        fontSize: AppFontSizes.s50,
                        height: 1.05,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -2,
                        color: accent,
                      ),
                    ),
                  ),
                ),
                const Text(
                  'kcal',
                  style: TextStyle(
                    fontSize: AppFontSizes.s11,
                    color: AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.s10),
          Row(
            children: [
              Expanded(
                child: StatColumn(
                  label: '摄入',
                  value: '${intake.round()}',
                  unit: 'kcal',
                ),
              ),
              _divider(),
              Expanded(
                child: StatColumn(
                  label: '消耗',
                  value: '${burn.round()}',
                  unit: 'kcal',
                ),
              ),
              _divider(),
              Expanded(
                child: StatColumn(
                  label: '还可吃',
                  value: '${remaining < 0 ? 0 : remaining.round()}',
                  unit: 'kcal',
                  color: remaining < 0 ? AppColors.orange : AppColors.mint,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s12),
          Text(
            '基础代谢 ${bmr.round()} + 活动 ${activeCalories.round()} kcal · '
            '${health.stale ? '缓存数据' : health.source}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: AppFontSizes.s10_5,
              color: AppColors.muted,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _divider() => Container(
    width: 1,
    height: 28,
    color: Colors.white.withValues(alpha: 0.10),
  );
}

class _SourcePill extends StatelessWidget {
  const _SourcePill({
    required this.source,
    required this.stale,
    required this.loading,
  });

  final String source;
  final bool stale;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final demo = source.contains('演示') || source.contains('估算');
    final color = demo ? AppColors.orange : AppColors.mint;
    final label = loading
        ? '同步中'
        : stale
        ? '缓存数据'
        : source;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.s8,
        vertical: AppSpacing.s4,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadii.r99),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: AppSpacing.s5),
          Text(
            label,
            style: TextStyle(
              fontSize: AppFontSizes.s9_5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _MacroCard extends StatelessWidget {
  const _MacroCard({required this.totals, required this.targets});

  final DayTotals totals;
  final MacroTargets targets;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      radius: AppRadii.r26,
      padding: const EdgeInsets.all(AppSpacing.s18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '宏量目标',
                style: TextStyle(
                  fontSize: AppFontSizes.s16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                '目标 ${targets.calories} kcal',
                style: const TextStyle(
                  fontSize: AppFontSizes.s11,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s7),
          MacroProgressRow(
            label: '蛋白质',
            value: totals.proteinG,
            target: targets.proteinG,
            unit: 'g',
            color: AppColors.mint,
          ),
          MacroProgressRow(
            label: '脂肪',
            value: totals.fatG,
            target: targets.fatG,
            unit: 'g',
            color: AppColors.orange,
          ),
          MacroProgressRow(
            label: '碳水',
            value: totals.carbsG,
            target: targets.carbsG,
            unit: 'g',
            color: AppColors.blue,
          ),
          MacroProgressRow(
            label: '钠',
            value: totals.sodiumMg,
            target: targets.sodiumMg.toDouble(),
            unit: 'mg',
            color: AppColors.pink,
          ),
        ],
      ),
    );
  }
}

class _NoTargetsCard extends StatelessWidget {
  const _NoTargetsCard();

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      radius: AppRadii.r26,
      padding: const EdgeInsets.all(AppSpacing.s18),
      child: Row(
        children: [
          const Icon(Icons.flag_rounded, color: AppColors.orange),
          const SizedBox(width: AppSpacing.s12),
          const Expanded(
            child: Text(
              '还没有每日目标，先去设置热量和宏量。',
              style: TextStyle(fontSize: AppFontSizes.s13, height: 1.45),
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

class _FastingCard extends StatelessWidget {
  const _FastingCard({
    required this.plan,
    required this.status,
    required this.now,
  });

  final FastingPlan plan;
  final FastingStatus status;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final accent = !plan.enabled
        ? AppColors.muted
        : status.isEatingWindow
        ? AppColors.mint
        : AppColors.orange;
    final remaining = status.remaining(now);
    return GlassCard(
      radius: AppRadii.r26,
      padding: const EdgeInsets.all(AppSpacing.s18),
      child: Column(
        children: [
          Row(
            children: [
              Icon(Icons.timelapse_rounded, size: 20, color: accent),
              const SizedBox(width: AppSpacing.s10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plan.enabled ? '轻断食 · ${plan.protocol}' : '三餐模式',
                      style: const TextStyle(
                        fontSize: AppFontSizes.s15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s2),
                    Text(
                      plan.enabled
                          ? '${formatHour(plan.startHour)}–${formatHour(plan.endHour)} 进食'
                          : '轻断食未开启',
                      style: const TextStyle(
                        fontSize: AppFontSizes.s11,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (plan.enabled)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.s9,
                    vertical: AppSpacing.s4,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(AppRadii.r99),
                    border: Border.all(color: accent.withValues(alpha: 0.22)),
                  ),
                  child: Text(
                    status.label,
                    style: TextStyle(
                      fontSize: AppFontSizes.s10,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                )
              else
                TextButton(
                  onPressed: () => context.push('/settings/fasting'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.mint,
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.s8,
                    ),
                  ),
                  child: const Text('开启'),
                ),
            ],
          ),
          if (plan.enabled) ...[
            const SizedBox(height: AppSpacing.s14),
            Row(
              children: [
                Text(
                  status.isEatingWindow ? '进食窗口剩余' : '距离下次进食',
                  style: const TextStyle(
                    fontSize: AppFontSizes.s11,
                    color: AppColors.muted,
                  ),
                ),
                const Spacer(),
                Text(
                  formatDuration(remaining),
                  style: TextStyle(
                    fontSize: AppFontSizes.s13,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.s7),
            ProgressBar(value: status.progress(now), color: accent),
            const SizedBox(height: AppSpacing.s8),
            Text(
              status.isEatingWindow
                  ? '可以正常吃饭，记得给下一餐留点空间。'
                  : '只喝水、无糖茶或黑咖啡；实在饿可以少量黄瓜或番茄。',
              style: const TextStyle(
                fontSize: AppFontSizes.s10_5,
                color: AppColors.muted,
                height: 1.45,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TodayEntriesCard extends StatelessWidget {
  const _TodayEntriesCard({required this.entries, required this.onOpenLog});

  final List<MealEntry> entries;
  final VoidCallback onOpenLog;

  @override
  Widget build(BuildContext context) {
    final latest = entries.reversed.take(3).toList();
    return GlassCard(
      radius: AppRadii.r26,
      padding: const EdgeInsets.all(AppSpacing.s18),
      child: Column(
        children: [
          Row(
            children: [
              const Text(
                '今日记录',
                style: TextStyle(
                  fontSize: AppFontSizes.s16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: onOpenLog,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.mint,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.s8,
                  ),
                ),
                child: Text(entries.isEmpty ? '去记录' : '全部 ${entries.length} 条'),
              ),
            ],
          ),
          if (entries.isEmpty)
            const Padding(
              padding: EdgeInsets.only(
                top: AppSpacing.s4,
                bottom: AppSpacing.s6,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.add_circle_outline_rounded,
                    size: 18,
                    color: AppColors.muted,
                  ),
                  SizedBox(width: AppSpacing.s8),
                  Expanded(
                    child: Text(
                      '还没有记录，先拍一张或手动添加。',
                      style: TextStyle(
                        fontSize: AppFontSizes.s12,
                        color: AppColors.muted,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final entry in latest)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.s9),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: AppColors.mint.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(AppRadii.r10),
                      ),
                      child: Icon(
                        _mealIcon(entry.mealType),
                        size: 16,
                        color: AppColors.mint,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: AppFontSizes.s13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s2),
                          Text(
                            '${mealTypeLabel(entry.mealType)} · ${formatTime(entry.eatenAt)}',
                            style: const TextStyle(
                              fontSize: AppFontSizes.s10_5,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '${entry.calories.round()} kcal',
                      style: const TextStyle(
                        fontSize: AppFontSizes.s12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  IconData _mealIcon(String mealType) => switch (mealType) {
    'breakfast' => Icons.free_breakfast_rounded,
    'lunch' => Icons.lunch_dining_rounded,
    'dinner' => Icons.dinner_dining_rounded,
    _ => Icons.cookie_rounded,
  };
}
