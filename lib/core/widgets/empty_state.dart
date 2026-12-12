import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Friendly empty state. The icon lives on accentSoft, copy uses accessible
/// secondary text, and an optional primary action is always supplied by the
/// caller when the next step is obvious.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (compact) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: t.space.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: t.accentSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 20, color: t.accentStrong),
            ),
            SizedBox(width: t.space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: t.text.bodyStrong),
                  if (message != null) ...[
                    SizedBox(height: t.space.xxs),
                    Text(message!, style: t.text.caption),
                  ],
                  if (action != null) ...[
                    SizedBox(height: t.space.sm),
                    action!,
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.symmetric(
        vertical: t.space.xxl,
        horizontal: t.space.md,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: t.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 26, color: t.accentStrong),
          ),
          SizedBox(height: t.space.md),
          Text(title, style: t.text.bodyStrong, textAlign: TextAlign.center),
          if (message != null) ...[
            SizedBox(height: t.space.xs),
            Text(message!, style: t.text.caption, textAlign: TextAlign.center),
          ],
          if (action != null) ...[SizedBox(height: t.space.lg), action!],
        ],
      ),
    );
  }
}
