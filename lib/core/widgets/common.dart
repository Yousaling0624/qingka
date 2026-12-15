import 'package:flutter/material.dart';

import '../theme/accent_palette.dart';
import '../theme/app_motion.dart';
import '../theme/app_tokens.dart';
import '../theme/glass.dart';
import 'app_card.dart';
import 'macro_bar.dart';

export 'empty_state.dart';

/// Bottom inset for scrollable root tabs inside the shell.
///
/// The shell's `extendBody` Scaffold already adds the floating navigation
/// (capsule + gap + safe area) to [MediaQueryData.padding], so this only adds
/// the breathing gap above it. Top padding clears the status bar for screens
/// not using `AppPageScaffold`.
EdgeInsets pagePaddingFor(BuildContext context) {
  final media = MediaQuery.of(context);
  return EdgeInsets.fromLTRB(
    AppSpacing.s16,
    media.padding.top + AppSpacing.s8,
    AppSpacing.s16,
    media.padding.bottom + AppMetrics.pageBottomGap,
  );
}

String formatDuration(Duration duration) {
  final safe = duration.isNegative ? Duration.zero : duration;
  final hours = safe.inHours;
  final minutes = safe.inMinutes.remainder(60);
  if (hours > 0) {
    return '$hours 小时 ${minutes.toString().padLeft(2, '0')} 分';
  }
  return '$minutes 分';
}

String formatHour(int hour) => '${hour.toString().padLeft(2, '0')}:00';

/// Group label above settings cards. 13sp/w500 secondary, inset 4dp.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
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
        bottom: t.space.sm,
        top: t.space.xxs,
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

/// Simple solid progress bar. The track defaults to the fill color at 12%.
/// The fill eases to its new width so logging or editing a meal reads as a
/// change rather than a jump.
class ProgressBar extends StatelessWidget {
  const ProgressBar({
    super.key,
    required this.value,
    required this.color,
    this.height = 8,
    this.background,
  });

  final double value;
  final Color color;
  final double height;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ClipRRect(
      borderRadius: BorderRadius.circular(t.radii.pill),
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: background ?? t.trackOf(color)),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: value.clamp(0.0, 1.0).toDouble()),
              duration: AppMotion.duration(context, AppMotion.ring),
              curve: AppMotion.easeOutCubic,
              builder: (context, animated, _) => Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: animated,
                  heightFactor: 1,
                  child: ColoredBox(color: color),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Backwards-compatible wrapper around [MacroBar].
class MacroProgressRow extends StatelessWidget {
  const MacroProgressRow({
    super.key,
    required this.label,
    required this.value,
    required this.target,
    required this.unit,
    required this.color,
  });

  final String label;
  final double value;
  final double target;
  final String unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return MacroBar(
      label: label,
      value: value,
      target: target,
      unit: unit,
      color: color,
    );
  }
}

class StatColumn extends StatelessWidget {
  const StatColumn({
    super.key,
    required this.label,
    required this.value,
    this.unit,
    this.color,
    this.alignment = CrossAxisAlignment.center,
  });

  final String label;
  final String value;
  final String? unit;
  final Color? color;
  final CrossAxisAlignment alignment;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: alignment,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: t.text.caption),
        SizedBox(height: t.space.xxs),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: value,
                  style: t.text.number.copyWith(
                    color: color == null
                        ? t.textPrimary
                        : AccentPalette.ensureContrast(color!, t.cardMuted),
                  ),
                ),
                if (unit != null)
                  TextSpan(text: ' $unit', style: t.text.caption),
              ],
            ),
            maxLines: 1,
            textAlign: alignment == CrossAxisAlignment.start
                ? TextAlign.left
                : TextAlign.center,
          ),
        ),
      ],
    );
  }
}

class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i != children.length - 1)
              Container(
                height: t.space.hairline,
                margin: const EdgeInsets.only(left: AppMetrics.dividerIndent),
                color: t.divider,
              ),
          ],
        ],
      ),
    );
  }
}

class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.iconColor,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = iconColor ?? t.accentStrong;
    final tint = t.tintOf(accent, 0.14);
    final glyph = AccentPalette.ensureContrast(accent, tint, 3);
    final row = Container(
      constraints: const BoxConstraints(minHeight: AppMetrics.settingRowHeight),
      padding: EdgeInsets.symmetric(
        horizontal: t.space.lg,
        vertical: t.space.sm,
      ),
      child: Row(
        children: [
          Container(
            width: AppMetrics.iconTileSize,
            height: AppMetrics.iconTileSize,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: tint,
              borderRadius: BorderRadius.circular(t.radii.iconTile),
            ),
            child: Icon(icon, size: AppMetrics.iconGlyphSize, color: glyph),
          ),
          SizedBox(width: t.space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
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
                    style: t.text.caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          SizedBox(width: t.space.sm),
          trailing ??
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: t.textTertiary,
              ),
        ],
      ),
    );

    if (onTap == null) return row;
    return PressableScale(onTap: onTap, child: row);
  }
}

/// Rounded-square feature icon: soft tinted fill plus the feature colour.
class FeatureIcon extends StatelessWidget {
  const FeatureIcon({
    super.key,
    required this.icon,
    required this.color,
    this.size = 32,
    this.iconSize = 18,
  });

  final IconData icon;
  final Color color;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tint = t.tintOf(color, 0.14);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(t.radii.iconTile),
      ),
      child: Icon(
        icon,
        size: iconSize,
        color: AccentPalette.ensureContrast(color, tint, 3),
      ),
    );
  }
}

/// Switch whose active track uses the owning feature's colour.
class FeatureSwitch extends StatelessWidget {
  const FeatureSwitch({
    super.key,
    required this.value,
    required this.color,
    this.onChanged,
  });

  final bool value;
  final Color color;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = SwitchTheme.of(context);
    return SwitchTheme(
      data: theme.copyWith(
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return color;
          return t.switchOff;
        }),
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      child: Switch(value: value, onChanged: onChanged),
    );
  }
}

/// One label/value line for connection settings. 52dp tall, inline editable
/// screens wrap their own field but keep these metrics.
class SettingsValueRow extends StatelessWidget {
  const SettingsValueRow({
    super.key,
    required this.label,
    required this.value,
    this.onTap,
    this.trailing,
    this.valueColor,
    this.showChevron = true,
    this.valueWidget,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Color? valueColor;
  final bool showChevron;
  final Widget? valueWidget;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final row = Container(
      constraints: const BoxConstraints(minHeight: AppMetrics.inputRowHeight),
      padding: EdgeInsets.symmetric(
        horizontal: t.space.lg,
        vertical: t.space.xs,
      ),
      child: Row(
        children: [
          Text(label, style: t.text.caption),
          SizedBox(width: t.space.md),
          Expanded(
            child:
                valueWidget ??
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: t.text.body.copyWith(
                    color: valueColor ?? t.textPrimary,
                  ),
                ),
          ),
          if (trailing != null) ...[
            SizedBox(width: t.space.sm),
            trailing!,
          ] else if (showChevron) ...[
            SizedBox(width: t.space.xxs),
            Icon(Icons.chevron_right_rounded, size: 18, color: t.textTertiary),
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return PressableScale(onTap: onTap, child: row);
  }
}

/// Compact 13sp notice bar with a tinted background. Replaces the old large
/// warning blocks; callers pass the semantic colour (accent or warning).
class InlineNotice extends StatelessWidget {
  const InlineNotice({
    super.key,
    required this.message,
    this.icon = Icons.info_outline_rounded,
    this.color,
    this.action,
  });

  final String message;
  final IconData icon;
  final Color? color;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tone = color ?? t.textSecondary;
    final background = t.tintOf(tone, 0.12);
    final textColor = AccentPalette.ensureContrast(tone, background, 4.5);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: t.space.md,
        vertical: t.space.sm + t.space.xxxs,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(t.radii.nested),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: t.space.xxxs),
            child: Icon(icon, size: 17, color: textColor),
          ),
          SizedBox(width: t.space.sm),
          Expanded(
            child: Text(
              message,
              style: t.text.caption.copyWith(color: textColor),
            ),
          ),
          if (action != null) ...[SizedBox(width: t.space.sm), action!],
        ],
      ),
    );
  }
}

Future<T?> showAppSheet<T>(BuildContext context, Widget child) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (sheetContext) {
      final bottomInset = MediaQuery.of(sheetContext).viewInsets.bottom;
      final maxHeight = MediaQuery.of(sheetContext).size.height * 0.82;
      return Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: AppSheet(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(child: child),
          ),
        ),
      );
    },
  );
}

void showAppSnack(
  BuildContext context,
  String message, {
  bool error = false,
  SnackBarAction? action,
}) {
  final t = context.tokens;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: error ? t.warningStrong : null,
      duration: Duration(seconds: action == null ? 2 : 4),
      persist: false,
      action: action,
    ),
  );
}

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确认',
  bool destructive = false,
}) async {
  final t = context.tokens;
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(message, style: t.text.body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(backgroundColor: t.warningStrong)
              : null,
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}
