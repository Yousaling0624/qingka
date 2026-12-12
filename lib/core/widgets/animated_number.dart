import 'package:flutter/material.dart';

import '../theme/app_motion.dart';

/// Text that rolls from its previous value to [value] whenever the value
/// changes. Numbers use tabular figures via the supplied token style, so the
/// row never shifts while it animates.
///
/// The first build starts at zero, which makes hero totals feel alive without
/// a separate entrance animation.
class AnimatedNumber extends StatelessWidget {
  const AnimatedNumber({
    super.key,
    required this.value,
    required this.style,
    this.fractionDigits = 0,
    this.prefix = '',
    this.suffix = '',
    this.duration,
    this.formatter,
    this.textAlign,
    this.semanticsLabel,
  });

  final double value;
  final TextStyle style;
  final int fractionDigits;
  final String prefix;
  final String suffix;
  final Duration? duration;
  final String Function(double value)? formatter;
  final TextAlign? textAlign;
  final String? semanticsLabel;

  String _format(double value) {
    final body =
        formatter?.call(value) ?? value.toStringAsFixed(fractionDigits);
    return '$prefix$body$suffix';
  }

  @override
  Widget build(BuildContext context) {
    final effective = AppMotion.duration(context, duration ?? AppMotion.ring);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value),
      duration: effective,
      curve: AppMotion.easeOutCubic,
      builder: (context, animated, _) {
        final text = Text(
          _format(animated),
          style: style,
          textAlign: textAlign,
        );
        if (semanticsLabel == null) return text;
        return Semantics(
          label: semanticsLabel,
          excludeSemantics: true,
          child: text,
        );
      },
    );
  }
}
