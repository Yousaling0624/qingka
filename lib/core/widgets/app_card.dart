import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_motion.dart';
import '../theme/app_tokens.dart';

/// Solid content surface. No border, no backdrop blur.
///
/// Tap handling includes the 0.98 press scale and selection haptic required by
/// the design system. Use [PressableScale] directly for non-card surfaces.
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.padding,
    this.radius,
    this.color,
    this.onTap,
    this.onLongPress,
    this.width,
    this.height,
    this.borderRadius,
    this.shadows,
    this.clipBehavior = Clip.none,
    this.semanticLabel,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double? radius;
  final Color? color;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;
  final List<BoxShadow>? shadows;
  final Clip clipBehavior;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final br = borderRadius ?? BorderRadius.circular(radius ?? t.radii.card);
    final surface = Container(
      width: width,
      height: height,
      padding: padding ?? EdgeInsets.all(t.space.card),
      clipBehavior: clipBehavior,
      decoration: BoxDecoration(
        color: color ?? t.card,
        borderRadius: br,
        boxShadow: shadows ?? t.shadows.card,
      ),
      child: child,
    );

    if (onTap == null && onLongPress == null) return surface;

    final interactive = PressableScale(
      onTap: onTap,
      onLongPress: onLongPress,
      child: surface,
    );
    if (semanticLabel == null) return interactive;
    return Semantics(button: true, label: semanticLabel, child: interactive);
  }
}

/// 0.98 press feedback with a selection haptic. Duration is fixed at 150ms so
/// every tappable surface feels the same.
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.98,
    this.haptic = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final bool haptic;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _pressed = false;

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  void _setPressed(bool value) {
    if (!_enabled || _pressed == value) return;
    setState(() => _pressed = value);
  }

  void _handleTapDown(TapDownDetails _) {
    _setPressed(true);
    if (widget.haptic) HapticFeedback.selectionClick();
  }

  void _handleTapCancel() => _setPressed(false);

  void _handleTap() {
    _setPressed(false);
    widget.onTap?.call();
  }

  void _handleLongPress() {
    _setPressed(false);
    widget.onLongPress?.call();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: _handleTapDown,
      onTapCancel: _handleTapCancel,
      onTap: widget.onTap == null ? null : _handleTap,
      onLongPress: widget.onLongPress == null ? null : _handleLongPress,
      child: AnimatedScale(
        scale: _pressed ? widget.scale : 1,
        duration: AppMotion.duration(context, AppMotion.press),
        curve: AppMotion.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Circular icon button used for back/calendar/edit actions.
class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.icon,
    this.onTap,
    this.size = 44,
    this.iconSize = 20,
    this.filled = false,
    this.tooltip,
    this.color,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final bool filled;
  final String? tooltip;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final fg = color ?? (filled ? t.accentStrong : t.textPrimary);
    final button = PressableScale(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: filled ? t.accentSoft : t.card,
          shape: BoxShape.circle,
          boxShadow: filled ? null : t.shadows.soft,
        ),
        child: Icon(icon, size: iconSize, color: fg),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}
