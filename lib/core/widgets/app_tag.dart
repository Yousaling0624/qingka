import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Small status/tag pill used for "第 N 天", meal tags and fasting state.
class AppTag extends StatelessWidget {
  const AppTag({
    super.key,
    required this.label,
    this.foreground,
    this.background,
    this.icon,
    this.dot = false,
  });

  final String label;
  final Color? foreground;
  final Color? background;
  final IconData? icon;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final fg = foreground ?? t.accentStrong;
    final bg = background ?? t.accentSoft;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: t.space.sm + t.space.xxs / 2,
        vertical: t.space.xxs,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(t.radii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot) ...[
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(shape: BoxShape.circle, color: fg),
            ),
            SizedBox(width: t.space.xxs + 1),
          ],
          if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            SizedBox(width: t.space.xxs),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
