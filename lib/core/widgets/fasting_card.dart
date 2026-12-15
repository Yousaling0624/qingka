import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/app_tokens.dart';
import '../widgets/common.dart';
import 'app_card.dart';
import 'app_tag.dart';

/// Compact fasting strip used on the home page. Countdown is the focal number;
/// the progress bar shows how far the current phase has advanced.
class FastingCard extends StatelessWidget {
  const FastingCard({
    super.key,
    required this.plan,
    required this.status,
    required this.now,
    this.onOpenSettings,
  });

  final FastingPlan plan;
  final FastingStatus status;
  final DateTime now;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (!plan.enabled) {
      return AppCard(
        padding: EdgeInsets.symmetric(
          horizontal: t.space.card,
          vertical: t.space.md,
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: t.cardMuted,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.timelapse_rounded,
                size: 18,
                color: t.textSecondary,
              ),
            ),
            SizedBox(width: t.space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('三餐模式', style: t.text.bodyStrong),
                  const SizedBox(height: 2),
                  Text('轻断食未开启', style: t.text.caption),
                ],
              ),
            ),
            TextButton(onPressed: onOpenSettings, child: const Text('去开启')),
          ],
        ),
      );
    }

    final eating = status.isEatingWindow;
    final accent = eating ? t.accentStrong : t.warningStrong;
    final remaining = status.remaining(now);
    final progress = status.progress(now);

    return AppCard(
      padding: EdgeInsets.all(t.space.card),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: eating ? t.accentSoft : t.warningSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.timelapse_rounded, size: 18, color: accent),
              ),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('轻断食 · 16:8', style: t.text.bodyStrong),
                    const SizedBox(height: 2),
                    Text(
                      '${formatHour(plan.startHour)}–'
                      '${formatHour(plan.endHour)} 进食 · ${plan.mealPlan.label}',
                      style: t.text.caption,
                    ),
                  ],
                ),
              ),
              AppTag(
                label: status.label,
                foreground: accent,
                background: eating ? t.accentSoft : t.warningSoft,
                dot: true,
              ),
            ],
          ),
          SizedBox(height: t.space.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(
                  eating ? '进食窗口剩余' : '距离下次进食',
                  style: t.text.caption,
                ),
              ),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.bottomRight,
                  child: Text(
                    formatDuration(remaining),
                    style: t.text.numberLarge.copyWith(color: accent),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.xs + 1),
          _ProgressLine(
            progress: progress,
            color: accent,
            trackColor: Color.alphaBlend(
              accent.withValues(alpha: 0.12),
              t.card,
            ),
          ),
          SizedBox(height: t.space.xs + 1),
          Text(
            eating ? '可以正常吃饭，记得给下一餐留点空间。' : '只喝水、无糖茶或黑咖啡；实在饿可以少量黄瓜或番茄。',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.caption,
          ),
        ],
      ),
    );
  }
}

class _ProgressLine extends StatelessWidget {
  const _ProgressLine({
    required this.progress,
    required this.color,
    required this.trackColor,
  });

  final double progress;
  final Color color;
  final Color trackColor;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ClipRRect(
      borderRadius: BorderRadius.circular(t.radii.pill),
      child: SizedBox(
        height: 6,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: trackColor),
            Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: progress.clamp(0.0, 1.0),
                child: ColoredBox(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
