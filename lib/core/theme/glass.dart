import 'dart:ui';

import 'package:flutter/material.dart';

import 'app_theme.dart';

/// When true, glass surfaces stop blurring the backdrop. This keeps the
/// visual language but is much cheaper on low-end Android devices.
final ValueNotifier<bool> reduceGlassNotifier = ValueNotifier<bool>(false);

class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [AppColors.bg, AppColors.bg2, AppColors.bg3]
                  : const [
                      AppColors.lightBg,
                      AppColors.lightBg2,
                      AppColors.lightBg3,
                    ],
            ),
          ),
        ),
        Positioned(
          top: -140,
          right: -100,
          child: _Glow(
            color: AppColors.mint.withValues(alpha: isDark ? 0.24 : 0.20),
            size: 380,
          ),
        ),
        Positioned(
          top: 260,
          left: -160,
          child: _Glow(
            color: AppColors.orange.withValues(alpha: isDark ? 0.13 : 0.12),
            size: 340,
          ),
        ),
        Positioned(
          bottom: -160,
          right: -80,
          child: _Glow(
            color: AppColors.focus.withValues(alpha: isDark ? 0.10 : 0.08),
            size: 360,
          ),
        ),
        Positioned.fill(child: child),
      ],
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
            stops: const [0.0, 1.0],
          ),
        ),
      ),
    );
  }
}

class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.s20),
    this.radius = 28,
    this.blur = 18,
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
    return ValueListenableBuilder<bool>(
      valueListenable: reduceGlassNotifier,
      builder: (context, reduce, _) {
        final content = _buildCard(context, reduce);
        if (onTap == null) return content;
        return GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: content,
        );
      },
    );
  }

  Widget _buildCard(BuildContext context, bool reduce) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final br = borderRadius ?? BorderRadius.circular(radius);
    final color = tint ?? Colors.white;
    return ClipRRect(
      borderRadius: br,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: reduce ? 0 : blur,
          sigmaY: reduce ? 0 : blur,
        ),
        child: Container(
          width: width,
          height: height,
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: br,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? [
                      color.withValues(alpha: 0.105),
                      color.withValues(alpha: 0.035),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.72),
                      Colors.white.withValues(alpha: 0.42),
                    ],
            ),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.14)
                  : Colors.white.withValues(alpha: 0.9),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.26 : 0.06),
                blurRadius: reduce ? 12 : 34,
                offset: const Offset(0, 16),
              ),
            ],
          ),
          child: child,
        ),
      ),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = color ?? Theme.of(context).colorScheme.primary;
    return GlassCard(
      radius: AppRadii.r999,
      blur: 14,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.s14,
        vertical: AppSpacing.s9,
      ),
      tint: selected ? accent : null,
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              size: 16,
              color: selected
                  ? (isDark ? Colors.black : Colors.white)
                  : (isDark ? AppColors.muted : AppColors.lightMuted),
            ),
            const SizedBox(width: AppSpacing.s6),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: AppFontSizes.s13,
              fontWeight: FontWeight.w600,
              color: selected
                  ? (isDark ? Colors.black : Colors.white)
                  : (isDark ? AppColors.text : AppColors.lightText),
            ),
          ),
        ],
      ),
    );
  }
}

class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    this.onTap,
    this.size = 46,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final button = GlassCard(
      width: size,
      height: size,
      radius: size / 2,
      blur: 14,
      padding: EdgeInsets.zero,
      onTap: onTap,
      child: Icon(
        icon,
        size: 21,
        color: isDark ? AppColors.text : AppColors.lightText,
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ValueListenableBuilder<bool>(
      valueListenable: reduceGlassNotifier,
      builder: (context, reduce, _) => ClipRRect(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadii.r32),
        ),
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: reduce ? 0 : 24,
            sigmaY: reduce ? 0 : 24,
          ),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.sheet.withValues(alpha: 0.88)
                  : Colors.white.withValues(alpha: 0.92),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(AppRadii.r32),
              ),
              border: Border(
                top: BorderSide(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.14)
                      : Colors.white,
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: AppSpacing.s16),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : Colors.black12,
                    borderRadius: BorderRadius.circular(AppRadii.r99),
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

class GradientText extends StatelessWidget {
  const GradientText(this.text, {super.key, required this.style, this.colors});

  final String text;
  final TextStyle style;
  final List<Color>? colors;

  @override
  Widget build(BuildContext context) {
    final palette =
        colors ??
        [
          Theme.of(context).colorScheme.primary,
          Theme.of(context).colorScheme.secondary,
        ];
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => LinearGradient(
        colors: palette,
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(bounds),
      child: Text(text, style: style),
    );
  }
}
