import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import '../utils/number_format.dart';
import 'app_card.dart';

/// The primary calorie ring. A CustomPainter draws a 12dp round-cap arc with a
/// same-hue sweep gradient; the value and arc animate for 600ms easeOutCubic.
class CalorieRingCard extends StatelessWidget {
  const CalorieRingCard({
    super.key,
    required this.intake,
    required this.burn,
    required this.deficit,
    required this.remaining,
    required this.targetCalories,
    required this.bmr,
    required this.activeCalories,
    this.onSetTarget,
  });

  final double intake;
  final double burn;
  final double deficit;
  final double remaining;
  final int targetCalories;
  final double bmr;
  final double activeCalories;
  final VoidCallback? onSetTarget;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasTarget = targetCalories > 0;
    final progress = hasTarget
        ? (intake / targetCalories).clamp(0.0, 1.0)
        : 0.0;
    final over = remaining < 0;
    final displayValue = remaining.abs();

    return AppCard(
      padding: EdgeInsets.fromLTRB(
        t.space.card,
        t.space.lg,
        t.space.card,
        t.space.md,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Text('今日热量', style: t.text.cardTitle),
              const Spacer(),
              if (hasTarget)
                Text('目标 $targetCalories kcal', style: t.text.caption),
            ],
          ),
          SizedBox(height: t.space.md),
          SizedBox(
            width: 190,
            height: 190,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: progress),
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) {
                return CustomPaint(
                  painter: _CalorieRingPainter(
                    progress: value,
                    accent: t.accent,
                    track: Color.alphaBlend(
                      t.accent.withValues(alpha: 0.12),
                      t.card,
                    ),
                  ),
                  child: Center(
                    child: hasTarget
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(over ? '已超出' : '还可吃', style: t.text.caption),
                              SizedBox(height: t.space.xxs),
                              TweenAnimationBuilder<double>(
                                tween: Tween<double>(
                                  begin: 0,
                                  end: displayValue,
                                ),
                                duration: const Duration(milliseconds: 600),
                                curve: Curves.easeOutCubic,
                                builder: (context, value, _) {
                                  return Text(
                                    formatNutrient(value),
                                    style: t.text.numberHero.copyWith(
                                      color: over
                                          ? t.warningStrong
                                          : t.textPrimary,
                                    ),
                                  );
                                },
                              ),
                              Text('kcal', style: t.text.caption),
                              SizedBox(height: t.space.xxs),
                              Text(
                                '基础代谢 ${bmr.round()} + 活动 '
                                '${activeCalories.round()}',
                                textAlign: TextAlign.center,
                                style: t.text.caption,
                              ),
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('还没有每日目标', style: t.text.caption),
                              SizedBox(height: t.space.xs),
                              TextButton(
                                onPressed: onSetTarget,
                                child: const Text('去设置'),
                              ),
                            ],
                          ),
                  ),
                );
              },
            ),
          ),
          SizedBox(height: t.space.md),
          Divider(height: 1, color: t.divider),
          SizedBox(height: t.space.md),
          Row(
            children: [
              Expanded(
                child: _RingStat(label: '摄入', value: formatNutrient(intake)),
              ),
              _StatDivider(color: t.divider),
              Expanded(
                child: _RingStat(label: '消耗', value: burn.round().toString()),
              ),
              _StatDivider(color: t.divider),
              Expanded(
                child: _RingStat(
                  label: '热量缺口',
                  value:
                      '${deficit < 0 ? '-' : ''}'
                      '${formatNutrient(deficit.abs())}',
                  color: deficit < 0 ? t.warningStrong : t.accentStrong,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RingStat extends StatelessWidget {
  const _RingStat({required this.label, required this.value, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      children: [
        Text(label, style: t.text.caption),
        SizedBox(height: t.space.xxs),
        RichText(
          textAlign: TextAlign.center,
          text: TextSpan(
            children: [
              TextSpan(
                text: value,
                style: t.text.number.copyWith(color: color),
              ),
              TextSpan(text: ' kcal', style: t.text.caption),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatDivider extends StatelessWidget {
  const _StatDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(width: 1, height: 28, color: color);
  }
}

class _CalorieRingPainter extends CustomPainter {
  const _CalorieRingPainter({
    required this.progress,
    required this.accent,
    required this.track,
  });

  final double progress;
  final Color accent;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 12.0;
    final rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );

    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawArc(rect, 0, math.pi * 2, false, trackPaint);

    final clamped = progress.clamp(0.0, 1.0);
    if (clamped <= 0) return;

    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: math.pi * 3 / 2,
        colors: [accent.withValues(alpha: 0.72), accent],
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(rect);
    canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * clamped, false, arcPaint);
  }

  @override
  bool shouldRepaint(covariant _CalorieRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.accent != accent ||
        oldDelegate.track != track;
  }
}
