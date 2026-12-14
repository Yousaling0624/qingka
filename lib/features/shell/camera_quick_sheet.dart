import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_tag.dart';

/// Actions offered by the camera button's long-press sheet.
class CameraQuickSheet extends StatelessWidget {
  const CameraQuickSheet({
    super.key,
    required this.mealType,
    required this.onCamera,
    required this.onGallery,
    required this.onText,
    required this.onScan,
    required this.onDescribe,
    required this.onManual,
  });

  final String mealType;
  final VoidCallback onCamera;
  final VoidCallback onGallery;
  final VoidCallback onText;
  final VoidCallback onScan;
  final VoidCallback onDescribe;
  final VoidCallback onManual;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('记录一餐', style: t.text.section),
            SizedBox(width: t.space.sm),
            AppTag(
              label: mealTypeLabel(mealType),
              foreground: t.accentStrong,
              background: t.accentSoft,
            ),
          ],
        ),
        SizedBox(height: t.space.xxs),
        Text('选一种最顺手的方式开始记录', style: t.text.caption),
        SizedBox(height: t.space.lg),
        Row(
          children: [
            Expanded(
              child: _QuickTile(
                icon: Icons.photo_camera_rounded,
                label: '拍照',
                onTap: () => _run(context, onCamera),
              ),
            ),
            SizedBox(width: t.space.sm),
            Expanded(
              child: _QuickTile(
                icon: Icons.photo_library_rounded,
                label: '相册',
                onTap: () => _run(context, onGallery),
              ),
            ),
            SizedBox(width: t.space.sm),
            Expanded(
              child: _QuickTile(
                icon: Icons.keyboard_rounded,
                label: '文字输入',
                onTap: () => _run(context, onText),
              ),
            ),
            SizedBox(width: t.space.sm),
            Expanded(
              child: _QuickTile(
                icon: Icons.qr_code_scanner_rounded,
                label: '扫码',
                onTap: () => _run(context, onScan),
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.md),
        _QuickActionCard(
          icon: Icons.auto_awesome_rounded,
          iconColor: t.accentStrong,
          iconBackground: t.accentSoft,
          title: '一句话记录',
          subtitle: '说说吃了什么，AI 拆成食物，确认后记入',
          onTap: () => _run(context, onDescribe),
        ),
        SizedBox(height: t.space.sm),
        _QuickActionCard(
          icon: Icons.edit_note_rounded,
          iconColor: t.textSecondary,
          iconBackground: t.cardMuted,
          title: '手动添加食物',
          subtitle: '先创建食物，再去记录页加入某一餐',
          onTap: () => _run(context, onManual),
        ),
      ],
    );
  }

  void _run(BuildContext context, VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }
}

class _QuickActionCard extends StatelessWidget {
  const _QuickActionCard({
    required this.icon,
    required this.iconColor,
    required this.iconBackground,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBackground;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return PressableScale(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.all(t.space.md),
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: BorderRadius.circular(t.radii.button),
          boxShadow: t.shadows.soft,
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: iconBackground,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 20, color: iconColor),
            ),
            SizedBox(width: t.space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: t.text.bodyStrong),
                  SizedBox(height: t.space.xxxs),
                  Text(subtitle, style: t.text.caption),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 20, color: t.textTertiary),
          ],
        ),
      ),
    );
  }
}

class _QuickTile extends StatelessWidget {
  const _QuickTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return PressableScale(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(vertical: t.space.md),
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: BorderRadius.circular(t.radii.button),
          boxShadow: t.shadows.soft,
        ),
        child: Column(
          children: [
            Icon(icon, size: 22, color: t.accentStrong),
            SizedBox(height: t.space.xs),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.text.captionStrong.copyWith(color: t.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
