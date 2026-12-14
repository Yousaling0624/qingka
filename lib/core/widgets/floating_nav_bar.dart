import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

import '../theme/app_motion.dart';
import '../theme/app_tokens.dart';
import '../theme/glass.dart';
import '../theme/glass_tokens.dart';
import 'app_card.dart';

/// Floating capsule navigation for the five root destinations.
///
/// The capsule and the selection lens are real liquid glass surfaces: the
/// capsule frosts the page behind it, and the lens refracts the icon row with
/// a dispersive bevel. The camera stays a solid accent circle inside the bar.
///
/// Layout and routing are unchanged from the previous bar. Only the surface,
/// the selection indicator and its drag motion are new. [reduceGlassNotifier]
/// swaps both glass surfaces for opaque equivalents without changing layout.
class FloatingNavBar extends StatefulWidget {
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

  /// Surface keys used by widget tests and previews. They are not semantics.
  static const Key capsuleKey = ValueKey('floating-nav-capsule');
  static const Key lensKey = ValueKey('floating-nav-lens');

  @override
  State<FloatingNavBar> createState() => _FloatingNavBarState();
}

class _FloatingNavBarState extends State<FloatingNavBar>
    with SingleTickerProviderStateMixin {
  static const int _destinationCount = 4;
  static const double _cameraSlotWidth =
      AppMetrics.bottomNavCameraSize + AppSpacing.s16;

  /// Continuous destination position: `0..3`, including the camera gap.
  late final AnimationController _position;
  final ValueNotifier<double> _stretch = ValueNotifier<double>(0);

  double _width = 0;
  double _target = 0;
  bool _dragging = false;
  double _lastDragX = 0;
  Timer? _stretchDecay;

  _TabGeometry get _geometry => _TabGeometry(_width);

  @override
  void initState() {
    super.initState();
    _target = widget.index.toDouble();
    _position = AnimationController.unbounded(vsync: this, value: _target)
      ..addListener(_syncStretchFromVelocity);
    _position.addStatusListener(_onPositionStatus);
  }

  @override
  void didUpdateWidget(covariant FloatingNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index == oldWidget.index) return;
    final target = widget.index.toDouble();
    if (target == _target) return;
    // A drag release already retargets the spring with its release velocity;
    // restarting it here would kill that elastic overshoot.
    _springTo(target);
  }

  @override
  void dispose() {
    _stretchDecay?.cancel();
    _position
      ..removeListener(_syncStretchFromVelocity)
      ..removeStatusListener(_onPositionStatus)
      ..dispose();
    _stretch.dispose();
    super.dispose();
  }

  void _springTo(double target, {double velocity = 0}) {
    _target = target;
    if (AppMotion.reduce(context)) {
      _position.stop();
      _position.value = target;
      _stretch.value = 0;
      return;
    }
    final spring = SpringDescription.withDampingRatio(
      mass: GlassTokens.springMass,
      stiffness: GlassTokens.springStiffness,
      ratio: GlassTokens.springDampingRatio,
    );
    _position.animateWith(
      SpringSimulation(spring, _position.value, target, velocity),
    );
  }

  void _syncStretchFromVelocity() {
    if (_dragging || _width <= 0) return;
    final pixelsPerSecond = _position.velocity * _geometry.slotWidth;
    final strength = (pixelsPerSecond.abs() / GlassTokens.stretchSpeed).clamp(
      0.0,
      1.0,
    );
    if ((_stretch.value - strength).abs() > 0.001) {
      _stretch.value = strength;
    }
  }

  void _onPositionStatus(AnimationStatus status) {
    if (status.isAnimating || _dragging) return;
    _stretch.value = 0;
  }

  void _onDragStart(DragStartDetails details) {
    if (_width <= 0) return;
    _dragging = true;
    _stretchDecay?.cancel();
    _position.stop();
    _lastDragX = details.localPosition.dx;
    _position.value = _geometry
        .progressForX(details.localPosition.dx)
        .clamp(0.0, _destinationCount - 1.0);
    _stretch.value = 0;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    final dx = details.localPosition.dx;
    final delta = dx - _lastDragX;
    _lastDragX = dx;
    _position.value = _geometry
        .progressForX(dx)
        .clamp(0.0, _destinationCount - 1.0);
    // Drag updates arrive about once per frame; 60 scales the per-frame
    // delta into a rough px/s value for the stretch strength.
    final strength = (delta.abs() * 60 / GlassTokens.dragStretchSpeed).clamp(
      0.0,
      1.0,
    );
    _stretch.value = strength;
    _stretchDecay?.cancel();
    _stretchDecay = Timer(const Duration(milliseconds: 90), () {
      if (!mounted || !_dragging) return;
      _stretch.value = 0;
    });
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    _stretchDecay?.cancel();
    final target = _position.value.round().clamp(0, _destinationCount - 1);
    final velocity =
        details.velocity.pixelsPerSecond.dx / math.max(_geometry.slotWidth, 1);
    _target = target.toDouble();
    _springTo(target.toDouble(), velocity: velocity);
    if (target != widget.index) widget.onSelect(target);
  }

  void _onDragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _stretchDecay?.cancel();
    _springTo(widget.index.toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final reduceMotion = AppMotion.reduce(context);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppMetrics.bottomNavMargin,
        0,
        AppMetrics.bottomNavMargin,
        AppMetrics.bottomNavBottomGap + safeBottom,
      ),
      child: SizedBox(
        height: AppMetrics.bottomNavBarHeight,
        child: LayoutBuilder(
          builder: (context, constraints) {
            _width = constraints.maxWidth;
            return ValueListenableBuilder<bool>(
              valueListenable: reduceGlassNotifier,
              builder: (context, blurDisabled, child) {
                final solid =
                    blurDisabled ||
                    t.navStyle == NavStyle.solid ||
                    !ui.ImageFilter.isShaderFilterSupported ||
                    reduceMotion;
                final row = Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: GlassTokens.capsuleContentInset,
                  ),
                  child: _NavRow(
                    index: widget.index,
                    onSelect: widget.onSelect,
                    onCameraTap: widget.onCameraTap,
                    onCameraLongPress: widget.onCameraLongPress,
                  ),
                );
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: _onDragStart,
                  onHorizontalDragUpdate: _onDragUpdate,
                  onHorizontalDragEnd: _onDragEnd,
                  onHorizontalDragCancel: _onDragCancel,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        key: FloatingNavBar.capsuleKey,
                        child: _buildCapsule(
                          context,
                          t,
                          solid: solid,
                          // The opaque fallback paints the lens behind the
                          // row so the selected icon stays legible. Real glass
                          // transmits the row, so it stays inside the glass
                          // surface and is refracted by the lens.
                          row: solid ? null : row,
                        ),
                      ),
                      _buildLens(context, t, solid: solid),
                      if (solid)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(t.radii.nav),
                          child: row,
                        ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildCapsule(
    BuildContext context,
    AppTokens t, {
    required bool solid,
    required Widget? row,
  }) {
    final radius = BorderRadius.circular(t.radii.nav);
    final surface = SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ?row,
          IgnorePointer(
            child: CustomPaint(
              painter: _CapsuleBorderPainter(
                radius: t.radii.nav,
                dark: t.isDark,
              ),
            ),
          ),
        ],
      ),
    );

    if (solid) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: radius,
          border: Border.all(color: t.divider, width: t.space.hairline),
          boxShadow: t.shadows.nav,
        ),
        child: surface,
      );
    }

    final dark = t.isDark;
    return LiquidGlassLayer(
      settings: LiquidGlassSettings(
        refractionHeight: GlassTokens.capsuleRefractionHeight,
        refractionAmount: GlassTokens.capsuleRefractionAmount,
        frost: dark
            ? GlassTokens.capsuleFrostSigmaDark
            : GlassTokens.capsuleFrostSigmaLight,
        dispersion: GlassTokens.capsuleDispersion,
        highlight: dark
            ? GlassTokens.capsuleHighlightDark
            : GlassTokens.capsuleHighlightLight,
        contourStrength: GlassTokens.capsuleContourStrength,
        contourDirectionality: GlassTokens.capsuleContourDirectionality,
        bevelShadowStrength: GlassTokens.capsuleBevelShadowStrength,
      ),
      defaultAppearance: LiquidGlassAppearance(
        // The capsule face is a thin layer of the theme card colour: a white
        // wash in light mode and a smoked charcoal tint in dark mode.
        tint: t.card.withValues(
          alpha: dark
              ? GlassTokens.capsuleTintOpacityDark
              : GlassTokens.capsuleTintOpacityLight,
        ),
        colorModel: const LiquidGlassColorModel.direct(
          saturation: GlassTokens.capsuleSaturation,
          transmissionGamma: GlassTokens.capsuleTransmissionGamma,
        ),
      ),
      child: LiquidGlass(
        shape: LiquidRoundedSuperellipse(borderRadius: t.radii.nav),
        shadows: t.shadows.nav,
        child: surface,
      ),
    );
  }

  Widget _buildLens(BuildContext context, AppTokens t, {required bool solid}) {
    return AnimatedBuilder(
      animation: Listenable.merge([_position, _stretch]),
      child: RepaintBoundary(
        key: FloatingNavBar.lensKey,
        child: _buildLensSurface(t, solid: solid),
      ),
      builder: (context, child) {
        final geometry = _TabGeometry(_width);
        final position = _position.value.clamp(0.0, _destinationCount - 1.0);
        final stretch = _stretch.value.clamp(0.0, 1.0);
        final center = geometry.xForProgress(position);
        final width = geometry.lensWidth;
        return Positioned(
          left: center - width / 2,
          top: (AppMetrics.bottomNavBarHeight - GlassTokens.lensHeight) / 2,
          width: width,
          height: GlassTokens.lensHeight,
          child: IgnorePointer(
            child: Transform.scale(
              scaleX: 1 + GlassTokens.stretchRatio * stretch,
              scaleY: 1 - GlassTokens.squashRatio * stretch,
              alignment: Alignment.center,
              child: child,
            ),
          ),
        );
      },
    );
  }

  Widget _buildLensSurface(AppTokens t, {required bool solid}) {
    final radius = BorderRadius.circular(GlassTokens.lensRadius);

    if (solid) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: t.tintOf(t.accentStrong, 0.16),
          borderRadius: radius,
          border: Border.all(color: t.divider, width: t.space.hairline),
        ),
        child: const SizedBox.expand(),
      );
    }

    return LiquidGlass.withOwnLayer(
      settings: const LiquidGlassSettings(
        refractionHeight: GlassTokens.lensRefractionHeight,
        refractionAmount: GlassTokens.lensRefractionAmount,
        refractionFitsShape: false,
        backdropShrink: GlassTokens.lensBackdropShrink,
        frost: GlassTokens.lensFrostSigma,
        dispersion: GlassTokens.lensDispersion,
        highlight: GlassTokens.lensHighlight,
        contourStrength: GlassTokens.lensContourStrength,
        contourDirectionality: GlassTokens.lensContourDirectionality,
        bevelShadowStrength: GlassTokens.lensBevelShadowStrength,
      ),
      appearance: LiquidGlassAppearance(
        tint: t.accent.withValues(alpha: GlassTokens.lensTintOpacity),
        colorModel: const LiquidGlassColorModel.direct(
          saturation: GlassTokens.lensSaturation,
          transmissionGamma: GlassTokens.lensTransmissionGamma,
        ),
      ),
      shape: const LiquidRoundedSuperellipse(
        borderRadius: GlassTokens.lensRadius,
      ),
      child: SizedBox.expand(
        child: CustomPaint(painter: _LensEdgePainter(dark: t.isDark)),
      ),
    );
  }
}

/// Five equal-ish slots: four expanded destinations around the fixed camera.
///
/// The lens moves through a continuous `0..3` position. Between the two right
/// destinations it travels across the camera slot, which is wider than a tab.
class _TabGeometry {
  const _TabGeometry(this.width);

  final double width;

  double get slotWidth => math.max(
    (width -
            GlassTokens.capsuleContentInset * 2 -
            _FloatingNavBarState._cameraSlotWidth) /
        4,
    1,
  );

  double get lensWidth => slotWidth + GlassTokens.lensHorizontalOutset * 2;

  List<double> get _centers {
    final slot = slotWidth;
    const camera = _FloatingNavBarState._cameraSlotWidth;
    const left = GlassTokens.capsuleContentInset;
    return [
      left + slot * 0.5,
      left + slot * 1.5,
      left + slot * 2 + camera + slot * 0.5,
      left + slot * 3 + camera + slot * 0.5,
    ];
  }

  double xForProgress(double progress) {
    final centers = _centers;
    if (progress <= 0) return centers.first;
    if (progress >= 3) return centers.last;
    final index = progress.floor().clamp(0, 2);
    final t = progress - index;
    return centers[index] + (centers[index + 1] - centers[index]) * t;
  }

  double progressForX(double x) {
    final centers = _centers;
    if (x <= centers.first) return 0;
    if (x >= centers.last) return 3;
    for (var i = 0; i < centers.length - 1; i++) {
      final left = centers[i];
      final right = centers[i + 1];
      if (x <= right) return i + (x - left) / (right - left);
    }
    return 3;
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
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
    return Row(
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
    final color = selected
        ? t.accentStrong
        : (t.isDark ? t.navUnselected : GlassTokens.navUnselectedLight);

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
            child: Center(
              child: AnimatedScale(
                scale: selected ? GlassTokens.lensContentScale : 1,
                duration: duration,
                curve: AppMotion.easeOut,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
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
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                      child: Text(label),
                    ),
                  ],
                ),
              ),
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

/// 1px gradient rim on the outer capsule. Light mode keeps a crisp white
/// highlight (bright top-left, quiet bottom-right); dark mode falls back to a
/// faint hairline so the capsule is not outlined in white. Painted above the
/// glass and below the icons.
class _CapsuleBorderPainter extends CustomPainter {
  const _CapsuleBorderPainter({required this.radius, required this.dark});

  final double radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = GlassTokens.borderWidth / 2;
    final rect = Rect.fromLTWH(
      inset,
      inset,
      size.width - GlassTokens.borderWidth,
      size.height - GlassTokens.borderWidth,
    );
    if (rect.isEmpty) return;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final shader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        GlassTokens.highlightWhite.withValues(
          alpha: dark
              ? GlassTokens.capsuleBorderTopOpacityDark
              : GlassTokens.capsuleBorderTopOpacityLight,
        ),
        GlassTokens.highlightWhite.withValues(
          alpha: dark
              ? GlassTokens.capsuleBorderBottomOpacityDark
              : GlassTokens.capsuleBorderBottomOpacityLight,
        ),
      ],
    ).createShader(rect);
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = GlassTokens.borderWidth
        ..shader = shader,
    );
  }

  @override
  bool shouldRepaint(_CapsuleBorderPainter oldDelegate) =>
      oldDelegate.radius != radius || oldDelegate.dark != dark;
}

/// The lens thickness: bright top and bottom walls plus faint dark side
/// walls. The package supplies the refracted rim and glint; this painter adds
/// the crisp 1px lines called out by the design.
class _LensEdgePainter extends CustomPainter {
  const _LensEdgePainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final radius = Radius.circular(size.height / 2);
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(GlassTokens.borderWidth / 2),
      radius,
    );

    final sideShader = LinearGradient(
      colors: [
        GlassTokens.shadeBlack.withValues(
          alpha: GlassTokens.lensSideShadowOpacity,
        ),
        GlassTokens.shadeBlack.withValues(alpha: 0),
        GlassTokens.shadeBlack.withValues(alpha: 0),
        GlassTokens.shadeBlack.withValues(
          alpha: GlassTokens.lensSideShadowOpacity,
        ),
      ],
      stops: const [0, 0.22, 0.78, 1],
    ).createShader(rect);
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = GlassTokens.borderWidth
        ..shader = sideShader,
    );

    void highlight(double y, double opacity) {
      final line = Rect.fromLTWH(size.width * 0.16, y, size.width * 0.68, 1);
      final shader = LinearGradient(
        colors: [
          GlassTokens.highlightWhite.withValues(alpha: 0),
          GlassTokens.highlightWhite.withValues(alpha: opacity),
          GlassTokens.highlightWhite.withValues(alpha: 0),
        ],
        stops: const [0, 0.5, 1],
      ).createShader(line);
      canvas.drawRect(line, Paint()..shader = shader);
    }

    highlight(
      1.5,
      dark
          ? GlassTokens.lensTopHighlightOpacityDark
          : GlassTokens.lensTopHighlightOpacityLight,
    );
    highlight(
      size.height - 2.5,
      dark
          ? GlassTokens.lensBottomHighlightOpacityDark
          : GlassTokens.lensBottomHighlightOpacityLight,
    );
  }

  @override
  bool shouldRepaint(_LensEdgePainter oldDelegate) => oldDelegate.dark != dark;
}
