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
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.s18),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.mint.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.045),
          borderRadius: BorderRadius.circular(AppRadii.r20),
          border: Border.all(
            color: selected
                ? AppColors.mint.withValues(alpha: 0.6)
                : Colors.white.withValues(alpha: 0.10),
          ),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              size: 28,
              color: selected ? AppColors.mint : AppColors.muted,
            ),
            const SizedBox(height: AppSpacing.s7),
            Text(
              title,
              style: TextStyle(
                fontSize: AppFontSizes.s14,
                fontWeight: FontWeight.w700,
                color: selected ? AppColors.mint : AppColors.text,
              ),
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
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.s16,
          vertical: AppSpacing.s13,
        ),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.mint.withValues(alpha: 0.10)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(AppRadii.r20),
          border: Border.all(
            color: selected
                ? AppColors.mint.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.09),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: (selected ? AppColors.mint : AppColors.muted).withValues(
                  alpha: 0.12,
                ),
                borderRadius: BorderRadius.circular(AppRadii.r12),
              ),
              child: Icon(
                data.icon,
                size: 20,
                color: selected ? AppColors.mint : AppColors.muted,
              ),
            ),
            const SizedBox(width: AppSpacing.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    data.title,
                    style: TextStyle(
                      fontSize: AppFontSizes.s14,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppColors.mint : AppColors.text,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s2),
                  Text(
                    data.subtitle,
                    style: const TextStyle(
                      fontSize: AppFontSizes.s11,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              const Icon(
                Icons.check_circle_rounded,
                size: 20,
                color: AppColors.mint,
              ),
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
    return Row(
      children: [
        Icon(icon, size: 21, color: AppColors.mint),
        const SizedBox(width: AppSpacing.s12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: AppFontSizes.s14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.s3),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: AppFontSizes.s11,
                  color: AppColors.muted,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
        Switch.adaptive(
          value: value,
          activeThumbColor: AppColors.mint,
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
