import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../home/home_screen.dart';
import '../log/log_screen.dart';
import '../settings/settings_screen.dart';
import '../trends/trends_screen.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  int _index = 0;

  void _openCamera() {
    context.push('/photo?meal=${mealTypeForTime(DateTime.now())}');
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<DateTime>>(nowProvider, (_, next) {
      final now = next.value;
      if (now != null) {
        ref.read(selectedDayProvider.notifier).rollOver(now);
      }
    });

    final pages = [
      HomeScreen(onOpenLog: () => setState(() => _index = 1)),
      const LogScreen(),
      const TrendsScreen(),
      const SettingsScreen(),
    ];

    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        body: SafeArea(
          bottom: false,
          child: IndexedStack(index: _index, children: pages),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: AppSpacing.s10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.s16),
            child: GlassCard(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.s6,
                vertical: AppSpacing.s6,
              ),
              radius: AppRadii.r30,
              blur: 24,
              child: Row(
                children: [
                  _NavItem(
                    icon: Icons.home_rounded,
                    label: '首页',
                    selected: _index == 0,
                    onTap: () => setState(() => _index = 0),
                  ),
                  _NavItem(
                    icon: Icons.receipt_long_rounded,
                    label: '记录',
                    selected: _index == 1,
                    onTap: () => setState(() => _index = 1),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.s5,
                    ),
                    child: Semantics(
                      button: true,
                      label: '拍照记录',
                      child: GestureDetector(
                        onTap: _openCamera,
                        child: Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(AppRadii.r19),
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [AppColors.mint, AppColors.mintDeep],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.mint.withValues(alpha: 0.30),
                                blurRadius: 18,
                                offset: const Offset(0, 7),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.camera_alt_rounded,
                            color: AppColors.onMint,
                            size: 25,
                          ),
                        ),
                      ),
                    ),
                  ),
                  _NavItem(
                    icon: Icons.insights_rounded,
                    label: '趋势',
                    selected: _index == 2,
                    onTap: () => setState(() => _index = 2),
                  ),
                  _NavItem(
                    icon: Icons.person_rounded,
                    label: '我的',
                    selected: _index == 3,
                    onTap: () => setState(() => _index = 3),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.mint : AppColors.muted;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.s6),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.mint.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadii.r16),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 21, color: color),
              const SizedBox(height: AppSpacing.s2),
              Text(
                label,
                style: TextStyle(
                  fontSize: AppFontSizes.s10,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
