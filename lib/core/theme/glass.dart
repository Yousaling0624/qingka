import 'package:flutter/material.dart';

import '../widgets/app_card.dart';
import 'app_motion.dart';
import 'app_tokens.dart';

/// When true, glass surfaces stop blurring the backdrop. This keeps the
/// visual language but is much cheaper on low-end Android devices.
final ValueNotifier<bool> reduceGlassNotifier = ValueNotifier<bool>(false);

/// Solid page background with two very faint accent glows.
///
/// The glows do not decorate the page as much as they give the navigation's
/// refractive lens something to bend when a list rests above the bar. They are
/// painted behind every page and never intercept input.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: t.background),
        IgnorePointer(
          child: CustomPaint(painter: _AmbientGlowPainter(t.accent)),
        ),
        child,
      ],
    );
  }
}

/// Two low-opacity radial washes: one near the top-right, one behind the
/// floating footer. The footer one is what the glass capsule refracts.
class _AmbientGlowPainter extends CustomPainter {
  const _AmbientGlowPainter(this.accent);

  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    void glow(Offset center, double radius, double opacity) {
      final rect = Rect.fromCircle(center: center, radius: radius);
      final shader = RadialGradient(
        colors: [
          accent.withValues(alpha: opacity),
          accent.withValues(alpha: 0),
        ],
      ).createShader(rect);
      canvas.drawCircle(center, radius, Paint()..shader = shader);
    }

    glow(
      Offset(size.width * 1.02, -size.height * 0.02),
      size.width * 0.9,
      0.055,
    );
    glow(
      Offset(size.width * 0.18, size.height * 1.02),
      size.width * 0.85,
      0.04,
    );
  }

  @override
  bool shouldRepaint(_AmbientGlowPainter oldDelegate) =>
      oldDelegate.accent != accent;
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
        duration: AppMotion.duration(context, AppMotion.nav),
        curve: AppMotion.easeOut,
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
            Text(label, style: t.text.captionStrong.copyWith(color: fg)),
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

/// Solid bottom-sheet surface. Sheets are intentionally opaque: the spec keeps
/// backdrop blur for the floating navigation only.
class AppSheet extends StatelessWidget {
  const AppSheet({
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
    final radius = BorderRadius.vertical(top: Radius.circular(t.radii.sheet));
    final inset = padding.resolve(Directionality.of(context));
    return Container(
      padding: inset.add(
        EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      ),
      decoration: BoxDecoration(color: t.card, borderRadius: radius),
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
    );
  }
}
