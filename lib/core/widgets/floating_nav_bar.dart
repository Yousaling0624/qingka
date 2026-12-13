import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_motion.dart';
import '../theme/app_tokens.dart';
import '../theme/glass.dart';
import 'app_card.dart';

/// Floating capsule navigation for the five root destinations.
///
/// The camera is a solid accent circle *inside* the capsule rather than a
/// protruding notch: the bar keeps its 32dp radius and 64dp height. The only
/// glass surface on a tab page lives here; [reduceGlassNotifier] swaps it for a
/// solid capsule without changing the layout.
class FloatingNavBar extends StatelessWidget {
  const FloatingNavBar({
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
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final radius = BorderRadius.circular(t.radii.nav);
    final reduce = AppMotion.reduce(context);

    final items = Row(
      children: [
        _NavItem(
          selected: index == 0,
          outlined: Icons.home_outlined,
          filled: Icons.home_rounded,
          label: '首页',
          onTap: () => onSelect(0),
        ),
        _NavItem(
          selected: index == 1,
          outlined: Icons.receipt_long_outlined,
          filled: Icons.receipt_long_rounded,
          label: '记录',
          onTap: () => onSelect(1),
        ),
        _CameraSlot(onTap: onCameraTap, onLongPress: onCameraLongPress),
        _NavItem(
          selected: index == 2,
          outlined: Icons.insights_outlined,
          filled: Icons.insights_rounded,
          label: '趋势',
          onTap: () => onSelect(2),
        ),
        _NavItem(
          selected: index == 3,
          outlined: Icons.person_outline_rounded,
          filled: Icons.person_rounded,
          label: '我的',
          onTap: () => onSelect(3),
        ),
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppMetrics.bottomNavMargin,
        0,
        AppMetrics.bottomNavMargin,
        AppMetrics.bottomNavBottomGap + safeBottom,
      ),
      child: SizedBox(
        height: AppMetrics.bottomNavBarHeight,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: t.shadows.nav,
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: ValueListenableBuilder<bool>(
              valueListenable: reduceGlassNotifier,
              builder: (context, blurDisabled, child) {
                final solid = blurDisabled || t.navStyle == NavStyle.solid;
                if (solid) {
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      color: t.card,
                      borderRadius: radius,
                      border: Border.all(
                        color: t.divider,
                        width: t.space.hairline,
                      ),
                    ),
                    child: child,
                  );
                }
                return BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: reduce ? 0 : AppMetrics.bottomNavBlurSigma,
                    sigmaY: reduce ? 0 : AppMetrics.bottomNavBlurSigma,
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: t.glass,
                      borderRadius: radius,
                      border: Border.all(
                        color: t.glassBorder,
                        width: t.space.hairline,
                      ),
                    ),
                    child: child,
                  ),
                );
              },
              child: items,
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.selected,
    required this.outlined,
    required this.filled,
    required this.label,
    required this.onTap,
  });

  final bool selected;
  final IconData outlined;
  final IconData filled;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final duration = AppMotion.duration(context, AppMotion.nav);
    final color = selected ? t.textPrimary : t.navUnselected;

    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        child: PressableScale(
          onTap: onTap,
          scale: 0.94,
          child: SizedBox(
            height: AppMetrics.bottomNavBarHeight,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedSwitcher(
                  duration: duration,
                  switchInCurve: AppMotion.easeOut,
                  switchOutCurve: AppMotion.easeOut,
                  transitionBuilder: (child, animation) =>
                      FadeTransition(opacity: animation, child: child),
                  child: Icon(
                    selected ? filled : outlined,
                    key: ValueKey(selected),
                    size: 23,
                    color: color,
                  ),
                ),
                SizedBox(height: t.space.xxxs),
                AnimatedDefaultTextStyle(
                  duration: duration,
                  curve: AppMotion.easeOut,
                  style: t.text.nav.copyWith(
                    color: color,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                  child: Text(label),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CameraSlot extends StatelessWidget {
  const _CameraSlot({required this.onTap, required this.onLongPress});

  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      label: '拍照记录，长按查看更多方式',
      child: PressableScale(
        onTap: onTap,
        onLongPress: onLongPress,
        scale: 0.92,
        child: SizedBox(
          width: AppMetrics.bottomNavCameraSize + AppSpacing.s16,
          height: AppMetrics.bottomNavBarHeight,
          child: Center(
            child: Container(
              width: AppMetrics.bottomNavCameraSize,
              height: AppMetrics.bottomNavCameraSize,
              decoration: BoxDecoration(
                color: t.accentStrong,
                shape: BoxShape.circle,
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
    );
  }
}
