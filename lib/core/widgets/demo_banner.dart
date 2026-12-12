import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// The single demo-data notice allowed per page. It only appears when the
/// health source is actually the demo provider.
class DemoBanner extends StatelessWidget {
  const DemoBanner({super.key, this.text = '演示数据 · 健康消耗为模拟值'});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: t.space.md,
        vertical: t.space.xs + 1,
      ),
      decoration: BoxDecoration(
        color: t.warningSoft,
        borderRadius: BorderRadius.circular(t.radii.small),
      ),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: t.warning, shape: BoxShape.circle),
          ),
          SizedBox(width: t.space.sm),
          Expanded(
            child: Text(
              text,
              style: t.text.caption.copyWith(
                color: t.warningStrong,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
