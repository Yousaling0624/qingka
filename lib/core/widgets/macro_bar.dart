import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import '../utils/number_format.dart';

/// One macro row: color dot, label, "eaten / target g" and an 8dp bar.
/// The fill turns warning orange when the target is exceeded; the track is the
/// same hue at 12% alpha.
class MacroBar extends StatelessWidget {
  const MacroBar({
    super.key,
    required this.label,
    required this.value,
    required this.target,
    required this.unit,
    required this.color,
  });

  final String label;
  final double value;
  final double target;
  final String unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasTarget = target > 0;
    final over = hasTarget && value > target;
    final fill = over ? t.warning : color;
    final ratio = hasTarget ? (value / target).clamp(0.0, 1.0) : 0.0;
    final track = Color.alphaBlend(fill.withValues(alpha: 0.12), t.card);

    return Padding(
      padding: EdgeInsets.only(bottom: t.space.md),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              SizedBox(width: t.space.sm),
              Text(label, style: t.text.bodyStrong),
              const Spacer(),
              Text(
                hasTarget
                    ? '${formatNutrient(value)} / ${formatNutrient(target)} $unit'
                    : '未设置',
                style: t.text.numberSmall.copyWith(
                  color: over ? t.warningStrong : t.textSecondary,
                ),
              ),
            ],
          ),
          SizedBox(height: t.space.xs + 1),
          ClipRRect(
            borderRadius: BorderRadius.circular(t.radii.dot),
            child: SizedBox(
              height: 8,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: track),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: ratio,
                      child: ColoredBox(color: fill),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sodium is shown as a single supporting line rather than a fourth bar.
class SodiumRow extends StatelessWidget {
  const SodiumRow({super.key, required this.value, required this.target});

  final double value;
  final double target;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasTarget = target > 0;
    final over = hasTarget && value > target;
    return Container(
      padding: EdgeInsets.only(top: t.space.xs),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.divider)),
      ),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: t.sodium, shape: BoxShape.circle),
          ),
          SizedBox(width: t.space.sm),
          Text('钠', style: t.text.caption),
          const Spacer(),
          Text(
            hasTarget
                ? '${formatNutrient(value)} / ${formatNutrient(target)} mg'
                : '${formatNutrient(value)} mg',
            style: t.text.caption.copyWith(
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: over ? t.warningStrong : t.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
