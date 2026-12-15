import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_motion.dart';
import '../theme/app_tokens.dart';
import '../utils/number_format.dart';
import 'animated_number.dart';
import 'app_card.dart';

/// Neutral bento surface: solid card colour, 24dp radius, 20dp padding and no
/// shadow or border. Tap handling comes from [AppCard] so the press scale and
/// haptic match every other interactive surface.
class BentoCard extends StatelessWidget {
  const BentoCard({
    super.key,
    required this.child,
    this.padding,
    this.radius,
    this.color,
    this.height,
    this.onTap,
    this.onLongPress,
    this.semanticLabel,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double? radius;
  final Color? color;
  final double? height;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AppCard(
      padding: padding ?? EdgeInsets.all(t.space.card),
      radius: radius ?? t.radii.card,
      color: color ?? t.card,
      height: height,
      onTap: onTap,
      onLongPress: onLongPress,
      semanticLabel: semanticLabel,
      child: child,
    );
  }
}

/// Half-width companion to [BentoCard]. Slightly tighter padding keeps two
/// cards side by side readable at 320dp widths.
class HalfCard extends StatelessWidget {
  const HalfCard({
    super.key,
    required this.child,
    this.padding,
    this.height,
    this.onTap,
    this.onLongPress,
    this.semanticLabel,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double? height;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return BentoCard(
      padding: padding ?? EdgeInsets.all(t.space.lg),
      height: height,
      onTap: onTap,
      onLongPress: onLongPress,
      semanticLabel: semanticLabel,
      child: child,
    );
  }
}

/// Fade-and-rise entrance used once per page mount. Items stagger by 50ms;
/// reduced-motion users get the final layout immediately.
class StaggeredEntrance extends StatefulWidget {
  const StaggeredEntrance({
    super.key,
    required this.index,
    required this.child,
    this.offset = 12,
  });

  final int index;
  final Widget child;
  final double offset;

  @override
  State<StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<StaggeredEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.staggerItem + AppMotion.staggerInterval * widget.index,
  );
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    final total = _controller.duration!.inMilliseconds;
    final delay = AppMotion.staggerInterval.inMilliseconds * widget.index;
    final start = total == 0 ? 0.0 : delay / total;
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Interval(start, 1, curve: AppMotion.easeOutCubic),
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduce(context)) return widget.child;
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) => Opacity(
        opacity: _animation.value,
        child: Transform.translate(
          offset: Offset(0, widget.offset * (1 - _animation.value)),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}

/// Label + large number + unit. Numbers are tabular and can roll in with
/// [AnimatedNumber] when the caller wants the value transition.
class StatBlock extends StatelessWidget {
  const StatBlock({
    super.key,
    required this.label,
    required this.value,
    this.unit,
    this.color,
    this.align = CrossAxisAlignment.start,
    this.valueStyle,
  });

  final String label;
  final String value;
  final String? unit;
  final Color? color;
  final CrossAxisAlignment align;
  final TextStyle? valueStyle;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final textAlign = align == CrossAxisAlignment.center
        ? TextAlign.center
        : TextAlign.start;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: align,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: t.text.caption,
        ),
        SizedBox(height: t.space.xxs),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: align == CrossAxisAlignment.center
              ? Alignment.center
              : Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                maxLines: 1,
                textAlign: textAlign,
                style: (valueStyle ?? t.text.numberLarge).copyWith(
                  color: color,
                ),
              ),
              if (unit != null) ...[
                SizedBox(width: t.space.xs),
                Text(unit!, style: t.text.unit),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One ring in a [RingGroup].
@immutable
class RingDatum {
  const RingDatum({
    required this.label,
    required this.value,
    required this.target,
    required this.color,
    this.unit = '',
    this.fractionDigits = 0,
    this.showTarget = false,
  });

  final String label;
  final double value;
  final double target;
  final Color color;
  final String unit;
  final int fractionDigits;

  /// Appends the daily recommendation after the intake, e.g. `163g/160g`.
  final bool showTarget;

  double get progress =>
      target <= 0 ? 0 : (value / target).clamp(0.0, 1.0).toDouble();

  bool get isOver => target > 0 && value > target;

  /// Portion of a full turn that represents the amount above [target].
  double get excess =>
      isOver ? ((value - target) / target).clamp(0.0, 1.0).toDouble() : 0.0;
}

/// 2x2 ring grid for calories, protein, carbs and fat. Each ring has a neutral
/// track and a round data-coloured arc that grows in over 600ms. Intake above
/// target overlays a red arc for the excess portion.
class RingGroup extends StatelessWidget {
  const RingGroup({
    super.key,
    required this.rings,
    this.columns = 2,
    this.rowGap,
    this.columnGap,
  });

  final List<RingDatum> rings;
  final int columns;
  final double? rowGap;
  final double? columnGap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gapX = columnGap ?? t.space.md;
    final gapY = rowGap ?? t.space.lg;
    final rows = <Widget>[];
    for (var i = 0; i < rings.length; i += columns) {
      final cells = <Widget>[];
      for (var j = 0; j < columns; j++) {
        final index = i + j;
        if (index >= rings.length) {
          cells.add(const Expanded(child: SizedBox.shrink()));
          continue;
        }
        if (j > 0) cells.add(SizedBox(width: gapX));
        cells.add(Expanded(child: _RingCell(datum: rings[index])));
      }
      if (rows.isNotEmpty) rows.add(SizedBox(height: gapY));
      rows.add(Row(children: cells));
    }
    return Column(mainAxisSize: MainAxisSize.min, children: rows);
  }
}

class _RingCell extends StatelessWidget {
  const _RingCell({required this.datum});

  final RingDatum datum;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final over = datum.isOver;
    final intakeColor = over ? t.excess : t.textPrimary;
    final targetLabel = datum.showTarget && datum.target > 0
        ? '/${formatNutrient(datum.target)}${datum.unit}'
        : null;
    final semanticsLabel =
        '${datum.label} 今日 ${formatNutrient(datum.value)}${datum.unit}'
        '${targetLabel == null ? '' : '，每日推荐 ${formatNutrient(datum.target)}${datum.unit}'}'
        '${over ? '，已超出 ${formatNutrient(datum.value - datum.target)}${datum.unit}' : ''}';

    return Row(
      children: [
        _AnimatedRing(datum: datum, excessColor: t.excess),
        SizedBox(width: t.space.xs),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                datum.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.text.caption,
              ),
              SizedBox(height: t.space.xxxs),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  AnimatedNumber(
                    value: datum.value,
                    fractionDigits: datum.fractionDigits,
                    formatter: formatNutrient,
                    style: t.text.numberSmall.copyWith(color: intakeColor),
                    semanticsLabel: semanticsLabel,
                  ),
                  if (datum.unit.isNotEmpty)
                    Text(
                      datum.unit,
                      style: t.text.nav.copyWith(color: intakeColor),
                    ),
                  if (targetLabel != null)
                    ExcludeSemantics(
                      child: Text(
                        targetLabel,
                        style: t.text.nav.copyWith(color: t.textSecondary),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AnimatedRing extends StatelessWidget {
  const _AnimatedRing({required this.datum, required this.excessColor});

  final RingDatum datum;
  final Color excessColor;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: datum.value),
      duration: AppMotion.duration(context, AppMotion.ring),
      curve: AppMotion.easeOutCubic,
      builder: (context, value, _) {
        final progress = datum.target <= 0
            ? 0.0
            : (value / datum.target).clamp(0.0, 1.0).toDouble();
        final excess = datum.target <= 0
            ? 0.0
            : ((value - datum.target) / datum.target)
                  .clamp(0.0, 1.0)
                  .toDouble();
        return SizedBox(
          width: AppMetrics.ringDiameter,
          height: AppMetrics.ringDiameter,
          child: CustomPaint(
            painter: _RingPainter(
              progress: progress,
              excess: excess,
              color: datum.color,
              excessColor: excessColor,
              track: t.track,
              stroke: AppMetrics.ringStroke,
            ),
          ),
        );
      },
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.excess,
    required this.color,
    required this.excessColor,
    required this.track,
    required this.stroke,
  });

  final double progress;
  final double excess;
  final Color color;
  final Color excessColor;
  final Color track;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - stroke) / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, paint..color = track);
    final rect = Rect.fromCircle(center: center, radius: radius);
    final sweep = 2 * math.pi * progress.clamp(0.0, 1.0);
    if (sweep > 0) {
      canvas.drawArc(rect, -math.pi / 2, sweep, false, paint..color = color);
    }
    final overSweep = 2 * math.pi * excess.clamp(0.0, 1.0);
    if (overSweep > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        overSweep,
        false,
        paint..color = excessColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress ||
      old.excess != excess ||
      old.color != color ||
      old.excessColor != excessColor ||
      old.track != track ||
      old.stroke != stroke;
}

/// Compact bar chart centred on a zero baseline. Positive values rise in
/// [positiveColor], negative values hang below in [negativeColor].
class MiniBarChart extends StatelessWidget {
  const MiniBarChart({
    super.key,
    required this.values,
    this.height = 44,
    this.positiveColor,
    this.negativeColor,
    this.labels,
    this.semanticsLabel,
  });

  final List<double> values;
  final double height;
  final Color? positiveColor;
  final Color? negativeColor;
  final List<String>? labels;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final chart = SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _MiniBarPainter(
          values: values,
          positive: positiveColor ?? t.accent,
          negative: negativeColor ?? t.warning,
          track: t.track,
          baseline: t.divider,
        ),
      ),
    );
    return Semantics(
      label: semanticsLabel,
      excludeSemantics: semanticsLabel != null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          chart,
          if (labels != null) ...[
            SizedBox(height: t.space.xs),
            Row(
              children: [
                for (var i = 0; i < values.length; i++)
                  Expanded(
                    child: Text(
                      i < labels!.length ? labels![i] : '',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: t.text.nav.copyWith(color: t.textSecondary),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniBarPainter extends CustomPainter {
  const _MiniBarPainter({
    required this.values,
    required this.positive,
    required this.negative,
    required this.track,
    required this.baseline,
  });

  final List<double> values;
  final Color positive;
  final Color negative;
  final Color track;
  final Color baseline;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final mid = size.height / 2;
    canvas.drawRect(
      Rect.fromLTWH(0, mid - 0.5, size.width, 1),
      Paint()..color = baseline,
    );

    final maxAbs = values.fold<double>(
      0,
      (value, item) => math.max(value, item.abs()),
    );
    final slot = size.width / values.length;
    final barWidth = math.min(8.0, slot * 0.46);
    final maxBar = math.max(0.0, mid - 2);

    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      final ratio = maxAbs == 0 ? 0.0 : value.abs() / maxAbs;
      final barHeight = ratio == 0 ? 2.0 : math.max(2.0, maxBar * ratio);
      final left = slot * i + (slot - barWidth) / 2;
      final rect = value >= 0
          ? Rect.fromLTWH(left, mid - barHeight, barWidth, barHeight)
          : Rect.fromLTWH(left, mid, barWidth, barHeight);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(barWidth / 2)),
        Paint()
          ..color = value == 0
              ? track
              : value > 0
              ? positive
              : negative,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MiniBarPainter old) =>
      old.values != values ||
      old.positive != positive ||
      old.negative != negative ||
      old.track != track ||
      old.baseline != baseline;
}

/// Inset row used inside bento cards (meal entries, recommendation items).
class NestedTile extends StatelessWidget {
  const NestedTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.padding,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final content = Container(
      constraints: const BoxConstraints(minHeight: AppMetrics.settingRowHeight),
      padding:
          padding ??
          EdgeInsets.symmetric(horizontal: t.space.md, vertical: t.space.sm),
      decoration: BoxDecoration(
        color: t.cardMuted,
        borderRadius: BorderRadius.circular(t.radii.nested),
      ),
      child: Row(
        children: [
          if (leading != null) ...[leading!, SizedBox(width: t.space.sm)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.bodyStrong,
                ),
                if (subtitle != null) ...[
                  SizedBox(height: t.space.xxxs),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.text.caption,
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[SizedBox(width: t.space.sm), trailing!],
        ],
      ),
    );

    if (onTap == null && onLongPress == null) return content;
    return PressableScale(
      onTap: onTap,
      onLongPress: onLongPress,
      child: content,
    );
  }
}

enum PillButtonStyle { primary, secondary }

/// Primary action (accentStrong, 50dp, radius 14) or secondary action
/// (nested background, accent text, 44dp, same radius). The "pill" name is
/// historical: rounded rectangles are the button shape; pills are reserved for
/// tags and segmented controls.
class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.label,
    this.onPressed,
    this.style = PillButtonStyle.secondary,
    this.icon,
    this.expand = false,
    this.height,
    this.loading = false,
    this.iconRotation,
  });

  final String label;
  final VoidCallback? onPressed;
  final PillButtonStyle style;
  final IconData? icon;
  final bool expand;
  final double? height;

  /// Optional turns driver for the leading [icon]; pass a repeating 0..1
  /// animation to spin a refresh icon while an action is running.
  final Animation<double>? iconRotation;

  /// Replaces the leading icon with an 18dp spinner while an async action runs.
  /// The label stays visible so the button keeps its width.
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final primary = style == PillButtonStyle.primary;
    final enabled = onPressed != null || loading;
    final foreground = primary ? t.onAccent : t.accentStrong;
    final background = primary ? t.accentStrong : t.cardMuted;
    final radius = t.radii.button;
    final resolvedHeight =
        height ??
        (primary
            ? AppMetrics.primaryButtonHeight
            : AppMetrics.secondaryButtonHeight);

    final button = Opacity(
      opacity: enabled ? 1 : 0.5,
      child: PressableScale(
        onTap: onPressed,
        child: Container(
          height: resolvedHeight,
          width: expand ? double.infinity : null,
          padding: EdgeInsets.symmetric(
            horizontal: primary ? t.space.lg : t.space.md,
          ),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(radius),
          ),
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (loading)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: foreground,
                  ),
                )
              else if (icon != null)
                iconRotation != null
                    ? RotationTransition(
                        turns: iconRotation!,
                        child: Icon(icon, size: 18, color: foreground),
                      )
                    : Icon(icon, size: 18, color: foreground),
              if (loading || icon != null) SizedBox(width: t.space.xs),
              if (expand)
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.text.button.copyWith(color: foreground),
                  ),
                )
              else
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.button.copyWith(color: foreground),
                ),
            ],
          ),
        ),
      ),
    );

    if (!expand) return button;
    return SizedBox(width: double.infinity, child: button);
  }
}

/// Quiet placeholder for cards without data. Never renders a large illustration.
class EmptyHint extends StatelessWidget {
  const EmptyHint({
    super.key,
    required this.title,
    this.message,
    this.icon,
    this.action,
    this.padding,
  });

  final String title;
  final String? message;
  final IconData? icon;
  final Widget? action;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: padding ?? EdgeInsets.all(t.space.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: t.cardMuted,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 20, color: t.textSecondary),
            ),
            SizedBox(height: t.space.sm),
          ],
          Text(
            title,
            textAlign: TextAlign.center,
            style: t.text.bodyStrong.copyWith(color: t.textSecondary),
          ),
          if (message != null) ...[
            SizedBox(height: t.space.xxs),
            Text(message!, textAlign: TextAlign.center, style: t.text.caption),
          ],
          if (action != null) ...[SizedBox(height: t.space.md), action!],
        ],
      ),
    );
  }
}

/// Group heading inside a page. 13sp/w500 secondary, inset 4dp. Card titles
/// carry more weight than these labels so hierarchy stays top-down.
class AppSectionTitle extends StatelessWidget {
  const AppSectionTitle({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(
        left: t.space.xxs,
        top: t.space.xxs,
        bottom: t.space.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.text.groupTitle),
                if (subtitle != null) ...[
                  SizedBox(height: t.space.xxxs),
                  Text(subtitle!, style: t.text.caption),
                ],
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Segmented control with a sliding white thumb. Used by trends (7/14/30) and
/// the appearance section in settings.
class AppSegmentedControl<T> extends StatelessWidget {
  const AppSegmentedControl({
    super.key,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    this.height = 40,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) labelOf;
  final ValueChanged<T> onChanged;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final index = values.indexOf(selected);
    final duration = AppMotion.duration(context, AppMotion.nav);

    return Container(
      height: height,
      decoration: BoxDecoration(
        color: t.cardMuted,
        borderRadius: BorderRadius.circular(t.radii.small),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const inset = 3.0;
          final segment = constraints.maxWidth / values.length;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (index >= 0)
                AnimatedPositioned(
                  duration: duration,
                  curve: AppMotion.easeOut,
                  left: index * segment + inset,
                  top: inset,
                  bottom: inset,
                  width: math.max(0.0, segment - inset * 2),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: t.card,
                      borderRadius: BorderRadius.circular(
                        t.radii.small - inset,
                      ),
                    ),
                  ),
                ),
              Positioned.fill(
                child: Row(
                  children: [
                    for (var i = 0; i < values.length; i++)
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: i == index,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              if (i != index) {
                                AppMotion.selectionHaptic();
                                onChanged(values[i]);
                              }
                            },
                            child: Center(
                              child: AnimatedDefaultTextStyle(
                                duration: duration,
                                curve: AppMotion.easeOut,
                                style: t.text.body.copyWith(
                                  fontWeight: i == index
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: i == index
                                      ? t.textPrimary
                                      : t.textSecondary,
                                ),
                                child: Text(labelOf(values[i])),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
