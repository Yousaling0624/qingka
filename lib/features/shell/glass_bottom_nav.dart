import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/widgets/app_card.dart';

/// Floating glass navigation. The only glass surface on a tab page besides
/// bottom sheets. The camera button is a solid accent circle that protrudes
/// 6dp above the bar; its hit target is not clipped by the bar's rounded clip.
class GlassBottomNav extends StatelessWidget {
  const GlassBottomNav({
    super.key,
    required this.index,
    required this.onSelect,
    required this.onCameraTap,
    required this.onCameraLongPress,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onCameraTap;
  final VoidCallback onCameraLongPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        t.space.lg,
        0,
        t.space.lg,
        t.space.sm + bottomInset,
      ),
      child: SizedBox(
        height: AppMetrics.bottomNavBarHeight + AppMetrics.bottomNavProtrusion,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.bottomCenter,
          children: [
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: AppMetrics.bottomNavBarHeight,
              child: _GlassBar(
                child: Row(
                  children: [
                    _NavItem(
                      icon: Icons.home_rounded,
                      label: '首页',
                      selected: index == 0,
                      onTap: () => onSelect(0),
                    ),
                    _NavItem(
                      icon: Icons.receipt_long_rounded,
                      label: '记录',
                      selected: index == 1,
                      onTap: () => onSelect(1),
                    ),
                    const SizedBox(width: 68),
                    _NavItem(
                      icon: Icons.insights_rounded,
                      label: '趋势',
                      selected: index == 2,
                      onTap: () => onSelect(2),
                    ),
                    _NavItem(
                      icon: Icons.person_rounded,
                      label: '我的',
                      selected: index == 3,
                      onTap: () => onSelect(3),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Center(
                child: Semantics(
                  button: true,
                  label: '拍照记录，长按查看更多方式',
                  child: GestureDetector(
                    onTap: onCameraTap,
                    onLongPress: onCameraLongPress,
                    child: Container(
                      width: AppMetrics.bottomNavCameraSize,
                      height: AppMetrics.bottomNavCameraSize,
                      decoration: BoxDecoration(
                        color: t.accentStrong,
                        shape: BoxShape.circle,
                        boxShadow: t.shadows.camera,
                      ),
                      child: Icon(
                        Icons.photo_camera_rounded,
                        size: 25,
                        color: t.onAccent,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GlassBar extends StatelessWidget {
  const _GlassBar({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final radius = BorderRadius.circular(t.radii.card);
    return Container(
      decoration: BoxDecoration(borderRadius: radius, boxShadow: t.shadows.nav),
      child: ClipRRect(
        borderRadius: radius,
        child: ValueListenableBuilder<bool>(
          valueListenable: reduceGlassNotifier,
          builder: (context, reduce, _) => BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: reduce ? 0 : 20,
              sigmaY: reduce ? 0 : 20,
            ),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: t.space.xs),
              decoration: BoxDecoration(
                color: reduce ? t.card.withValues(alpha: 0.97) : t.glass,
                borderRadius: radius,
                border: Border.all(color: t.glassBorder, width: 0.5),
              ),
              child: child,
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
    final t = context.tokens;
    final color = selected ? t.accentStrong : t.navUnselected;
    return Expanded(
      child: PressableScale(
        onTap: onTap,
        scale: 0.94,
        child: SizedBox(
          height: AppMetrics.bottomNavBarHeight,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: color),
              const SizedBox(height: 3),
              Text(
                label,
                style: t.text.nav.copyWith(
                  color: color,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              const SizedBox(height: 4),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: selected ? t.accentStrong : Colors.transparent,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
