part of '../onboarding_screen.dart';

class NutritionPreview {
  const NutritionPreview({
    required this.bmr,
    required this.tdee,
    required this.calories,
    required this.macros,
  });

  final double bmr;
  final double tdee;
  final int calories;
  final MacroTargets macros;
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.icon,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final fg = selected ? t.accentStrong : t.textSecondary;
    return PressableScale(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppMotion.nav),
        curve: AppMotion.easeOut,
        padding: EdgeInsets.symmetric(vertical: t.space.xl),
        decoration: BoxDecoration(
          color: selected ? t.accentSoft : t.card,
          borderRadius: BorderRadius.circular(t.radii.card),
        ),
        child: Column(
          children: [
            Icon(icon, size: AppMetrics.iconTileSize, color: fg),
            SizedBox(height: t.space.sm),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: t.text.bodyStrong.copyWith(color: fg)),
                if (selected) ...[
                  SizedBox(width: t.space.xxs),
                  Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: t.accentStrong,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityOption extends StatelessWidget {
  const _ActivityOption({
    required this.data,
    required this.selected,
    required this.onTap,
  });

  final _ActivityData data;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final fg = selected ? t.accentStrong : t.textPrimary;
    return PressableScale(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppMotion.nav),
        curve: AppMotion.easeOut,
        padding: EdgeInsets.symmetric(
          horizontal: t.space.lg,
          vertical: t.space.md,
        ),
        decoration: BoxDecoration(
          color: selected ? t.accentSoft : t.card,
          borderRadius: BorderRadius.circular(t.radii.card),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? t.card : t.cardMuted,
                borderRadius: BorderRadius.circular(t.radii.iconTile),
              ),
              child: Icon(
                data.icon,
                size: 20,
                color: selected ? t.accentStrong : t.textSecondary,
              ),
            ),
            SizedBox(width: t.space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    data.title,
                    style: t.text.bodyStrong.copyWith(color: fg),
                  ),
                  SizedBox(height: t.space.xxs),
                  Text(data.subtitle, style: t.text.caption),
                ],
              ),
            ),
            if (selected) ...[
              SizedBox(width: t.space.sm),
              Icon(Icons.check_circle_rounded, size: 20, color: t.accentStrong),
            ],
          ],
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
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
            icon,
            size: AppMetrics.iconGlyphSize,
            color: t.accentStrong,
          ),
        ),
        SizedBox(width: t.space.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: t.text.bodyStrong),
              SizedBox(height: t.space.xxs),
              Text(subtitle, style: t.text.caption),
            ],
          ),
        ),
        SizedBox(width: t.space.sm),
        Switch.adaptive(value: value, onChanged: onChanged),
      ],
    );
  }
}

class _LabeledNumberField extends StatelessWidget {
  const _LabeledNumberField({
    required this.label,
    required this.controller,
    required this.unit,
    required this.onChanged,
    this.decimal = false,
  });

  final String label;
  final TextEditingController controller;
  final String unit;
  final ValueChanged<String> onChanged;
  final bool decimal;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: t.text.captionStrong),
        SizedBox(height: t.space.xs),
        TextField(
          controller: controller,
          keyboardType: decimal
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.number,
          style: t.text.numberSmall,
          decoration: InputDecoration(
            isDense: true,
            suffixText: unit,
            suffixStyle: t.text.captionStrong,
          ),
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _ActivityData {
  const _ActivityData({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  final String key;
  final String title;
  final String subtitle;
  final IconData icon;
}

const _activities = [
  _ActivityData(
    key: 'sedentary',
    title: '久坐',
    subtitle: '办公室为主，几乎不运动',
    icon: Icons.chair_rounded,
  ),
  _ActivityData(
    key: 'light',
    title: '轻度活动',
    subtitle: '每周 1–3 次轻运动',
    icon: Icons.directions_walk_rounded,
  ),
  _ActivityData(
    key: 'moderate',
    title: '中度活动',
    subtitle: '每周 3–5 次运动',
    icon: Icons.directions_run_rounded,
  ),
  _ActivityData(
    key: 'active',
    title: '活跃',
    subtitle: '每周 6 次以上或体力工作',
    icon: Icons.fitness_center_rounded,
  ),
];

String _activityLabel(String key) => switch (key) {
  'sedentary' => '久坐',
  'light' => '轻度',
  'moderate' => '中度',
  'active' => '活跃',
  _ => '中度',
};
