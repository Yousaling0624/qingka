import 'dart:ui';

import 'package:flutter/material.dart';

import '../widgets/app_card.dart';
import 'app_tokens.dart';

/// When true, glass surfaces stop blurring the backdrop. This keeps the
/// visual language but is much cheaper on low-end Android devices.
final ValueNotifier<bool> reduceGlassNotifier = ValueNotifier<bool>(false);

/// Solid page background. The old mint glows and gradient wash are gone.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(color: context.tokens.background, child: child);
  }
}

/// Content surface. Despite the historical name this is now a solid white card
/// with a soft shadow. Backdrop blur is reserved for navigation and sheets.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.s16),
    this.radius = AppRadii.r20,
    this.blur = 0,
    this.tint,
    this.onTap,
    this.width,
    this.height,
    this.borderRadius,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double blur;
  final Color? tint;
  final VoidCallback? onTap;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final br = borderRadius ?? BorderRadius.circular(radius);
    final color = tint == null
        ? t.card
        : Color.alphaBlend(tint!.withValues(alpha: 0.06), t.card);
    return AppCard(
      padding: padding,
      width: width,
      height: height,
      color: color,
      borderRadius: br,
      onTap: onTap,
      child: child,
    );
  }
}

class GlassPill extends StatelessWidget {
  const GlassPill({
    super.key,
    required this.label,
    this.selected = false,
    this.onTap,
    this.icon,
    this.color,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final selectedFg = color ?? t.accentStrong;
    final selectedBg = color == null
        ? t.accentSoft
        : Color.alphaBlend(color!.withValues(alpha: 0.14), t.card);
    final fg = selected ? selectedFg : t.textSecondary;
    final bg = selected ? selectedBg : t.cardMuted;

    return PressableScale(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        padding: EdgeInsets.symmetric(
          horizontal: t.space.md,
          vertical: t.space.xs + 1,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(t.radii.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: fg),
              SizedBox(width: t.space.xs),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                height: 1.2,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    this.onTap,
    this.size = 44,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return AppIconButton(
      icon: icon,
      onTap: onTap,
      size: size,
      tooltip: tooltip,
    );
  }
}

/// The only other glass surface besides the bottom navigation.
class GlassSheet extends StatelessWidget {
  const GlassSheet({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.s20,
      AppSpacing.s12,
      AppSpacing.s20,
      AppSpacing.s24,
    ),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ValueListenableBuilder<bool>(
      valueListenable: reduceGlassNotifier,
      builder: (context, reduce, _) => ClipRRect(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(t.radii.sheet),
        ),
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: reduce ? 0 : 20,
            sigmaY: reduce ? 0 : 20,
          ),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: reduce ? t.card.withValues(alpha: 0.96) : t.glass,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(t.radii.sheet),
              ),
              border: Border.all(color: t.glassBorder, width: 0.5),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: EdgeInsets.only(bottom: t.space.lg),
                  decoration: BoxDecoration(
                    color: t.divider,
                    borderRadius: BorderRadius.circular(t.radii.pill),
                  ),
                ),
                child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
