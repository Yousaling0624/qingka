import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/accent_palette.dart';
import '../theme/app_motion.dart';
import '../theme/app_tokens.dart';
import 'app_card.dart';
import 'app_tag.dart';

/// Two guided 16:8 arrangements: three meals or two meals inside the 8-hour
/// eating window. Shared by onboarding and the fasting settings page.
class FastingPlanPicker extends StatelessWidget {
  const FastingPlanPicker({
    super.key,
    required this.selected,
    required this.onChanged,
    this.startHour = 12,
    this.embedded = false,
  });

  final FastingMealPlan selected;
  final ValueChanged<FastingMealPlan> onChanged;
  final int startHour;

  /// Uses the muted surface for cards placed inside another white card
  /// (onboarding) instead of sitting directly on the page background.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      children: [
        for (final plan in FastingMealPlan.values) ...[
          if (plan != FastingMealPlan.values.first)
            SizedBox(height: t.space.md),
          _FastingPlanOption(
            plan: plan,
            selected: plan == selected,
            startHour: startHour,
            embedded: embedded,
            onTap: () => onChanged(plan),
          ),
        ],
      ],
    );
  }
}

class _FastingPlanOption extends StatelessWidget {
  const _FastingPlanOption({
    required this.plan,
    required this.selected,
    required this.startHour,
    required this.embedded,
    required this.onTap,
  });

  final FastingMealPlan plan;
  final bool selected;
  final int startHour;
  final bool embedded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final base = embedded ? t.cardMuted : t.card;
    final selectedBg = Color.alphaBlend(
      t.fasting.withValues(alpha: embedded ? 0.14 : 0.10),
      base,
    );
    final accent = AccentPalette.ensureContrast(
      t.featureFasting,
      selected ? selectedBg : base,
      3,
    );
    final three = plan == FastingMealPlan.threeMeals;
    final schedule = _scheduleLabel(plan, startHour);
    final ratioText = three
        ? '早餐 30% · 午餐 40% · 晚餐 30%'
        : '第一餐 40–50% · 第二餐 50–60%';
    final description = three
        ? '适合新手或习惯一日三餐的人。把三餐压缩在 8 小时内完成，每餐保证质量。'
        : '更常见的 16+8 执行方式。窗口内只吃两顿正餐，热量相对平均，避免某一餐过撑。';

    return Semantics(
      button: true,
      selected: selected,
      label: '${plan.label}，$ratioText',
      child: PressableScale(
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.duration(context, AppMotion.nav),
          curve: AppMotion.easeOut,
          padding: EdgeInsets.all(t.space.lg),
          decoration: BoxDecoration(
            color: selected ? selectedBg : base,
            borderRadius: BorderRadius.circular(t.radii.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Color.alphaBlend(
                        t.fasting.withValues(alpha: 0.16),
                        selected ? selectedBg : base,
                      ),
                      borderRadius: BorderRadius.circular(t.radii.iconTile),
                    ),
                    child: Icon(
                      three ? Icons.restaurant_rounded : Icons.dining_rounded,
                      size: 19,
                      color: accent,
                    ),
                  ),
                  SizedBox(width: t.space.md),
                  Expanded(
                    child: Row(
                      children: [
                        Text(plan.label, style: t.text.cardTitle),
                        SizedBox(width: t.space.xs),
                        AppTag(
                          label: three ? '适合新手' : '更常见',
                          foreground: accent,
                          background: Color.alphaBlend(
                            t.fasting.withValues(alpha: 0.14),
                            selected ? selectedBg : base,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: t.space.sm),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 22,
                    color: selected ? accent : t.textTertiary,
                  ),
                ],
              ),
              SizedBox(height: t.space.md),
              Text(description, style: t.text.caption.copyWith(height: 1.45)),
              SizedBox(height: t.space.md),
              _RatioBar(plan: plan),
              SizedBox(height: t.space.xs),
              Text(
                ratioText,
                style: t.text.captionStrong.copyWith(color: t.textPrimary),
              ),
              SizedBox(height: t.space.sm),
              Row(
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    size: 14,
                    color: t.textSecondary,
                  ),
                  SizedBox(width: t.space.xxs + 1),
                  Expanded(
                    child: Text(
                      schedule,
                      style: t.text.caption.copyWith(
                        fontSize: AppFontSizes.s12,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
              if (!three) ...[
                SizedBox(height: t.space.xs),
                Text(
                  '第一餐吃得扎实一些；第二餐在窗口关闭前 1–2 小时，多蛋白和蔬菜、不宜油腻。',
                  style: t.text.caption.copyWith(height: 1.45),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RatioBar extends StatelessWidget {
  const _RatioBar({required this.plan});

  final FastingMealPlan plan;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final segments = plan == FastingMealPlan.threeMeals
        ? const [(30, 1.0), (40, 0.72), (30, 0.46)]
        : const [(45, 1.0), (55, 0.66)];
    return ClipRRect(
      borderRadius: BorderRadius.circular(t.radii.pill),
      child: SizedBox(
        height: 6,
        child: Row(
          children: [
            for (var i = 0; i < segments.length; i++) ...[
              if (i > 0) SizedBox(width: t.space.xxxs),
              Expanded(
                flex: segments[i].$1,
                child: ColoredBox(
                  color: t.fasting.withValues(alpha: segments[i].$2),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _scheduleLabel(FastingMealPlan plan, int startHour) {
  final start = startHour * 60;
  final end = start + FastingPlan.eatingHours * 60;
  if (plan == FastingMealPlan.threeMeals) {
    return '示例：${_time(start)} 第一餐 · '
        '${_time(start + 210)} 加餐/轻食 · ${_time(end - 60)} 第三餐';
  }
  return '示例：${_time(start + 60)} 第一餐 · ${_time(end - 60)} 第二餐';
}

String _time(int minutes) {
  final wrapped = minutes % (24 * 60);
  final hour = (wrapped ~/ 60).toString().padLeft(2, '0');
  final minute = (wrapped % 60).toString().padLeft(2, '0');
  return '$hour:$minute';
}
