import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_tag.dart';

/// Quick-log actions opened by tapping the centre button in the floating nav.
///
/// High-frequency methods (camera, one-line description, barcode scan, food
/// search) are grouped first; gallery import and creating a new food sit in a
/// quieter secondary area.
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
        _PrimaryCameraAction(onTap: () => _run(context, onCamera)),
        SizedBox(height: t.space.md),
        _QuickPair(
          children: [
            _QuickActionTile(
              icon: Icons.auto_awesome_rounded,
              accent: t.accentStrong,
              title: '一句话记录',
              subtitle: '说说吃了什么，AI 拆成食物',
              onTap: () => _run(context, onDescribe),
            ),
            _QuickActionTile(
              icon: Icons.qr_code_scanner_rounded,
              accent: t.protein,
              title: '扫码添加',
              subtitle: '扫描包装条码，自动查营养',
              onTap: () => _run(context, onScan),
            ),
          ],
        ),
        SizedBox(height: t.space.sm),
        _QuickPair(
          children: [
            _QuickActionTile(
              icon: Icons.search_rounded,
              accent: t.carbs,
              title: '搜索添加',
              subtitle: '从食物库搜索或手动输入',
              onTap: () => _run(context, onText),
            ),
            _QuickActionTile(
              icon: Icons.photo_library_rounded,
              accent: t.fat,
              title: '相册导入',
              subtitle: '从相册选照片识别',
              onTap: () => _run(context, onGallery),
            ),
          ],
        ),
        SizedBox(height: t.space.md),
        _SecondaryActionRow(
          icon: Icons.edit_note_rounded,
          title: '新建食物',
          subtitle: '添加到我的食物库，之后可随时选用',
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

class _PrimaryCameraAction extends StatelessWidget {
  const _PrimaryCameraAction({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return PressableScale(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.all(t.space.lg),
        decoration: BoxDecoration(
          color: t.accentStrong,
          borderRadius: BorderRadius.circular(t.radii.button),
        ),
        child: Row(
          children: [
            Icon(
              Icons.photo_camera_rounded,
              size: AppSpacing.s24,
              color: t.onAccent,
            ),
            SizedBox(width: t.space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '拍照识别',
                    style: t.text.button.copyWith(color: t.onAccent),
                  ),
                  SizedBox(height: t.space.xxxs),
                  Text(
                    '拍下这一餐，自动估算热量与营养',
                    style: t.text.caption.copyWith(
                      color: t.onAccent.withValues(alpha: 0.88),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: t.space.sm),
            Icon(
              Icons.chevron_right_rounded,
              size: AppSpacing.s20,
              color: t.onAccent,
            ),
          ],
        ),
      ),
    );
  }
}

/// Two equal-height tiles side by side. Intrinsic height keeps the pair aligned
/// even when one subtitle wraps at large text scales.
class _QuickPair extends StatelessWidget {
  const _QuickPair({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(width: t.space.sm),
            Expanded(child: children[i]),
          ],
        ],
      ),
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color accent;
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
          color: t.cardMuted,
          borderRadius: BorderRadius.circular(t.radii.button),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: AppSpacing.s32,
              height: AppSpacing.s32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: t.tintOf(accent, 0.14),
                borderRadius: BorderRadius.circular(t.radii.iconTile),
              ),
              child: Icon(icon, size: AppSpacing.s18, color: accent),
            ),
            SizedBox(height: t.space.sm),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.text.bodyStrong,
            ),
            SizedBox(height: t.space.xxxs),
            Text(
              subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.text.caption,
            ),
          ],
        ),
      ),
    );
  }
}

class _SecondaryActionRow extends StatelessWidget {
  const _SecondaryActionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return PressableScale(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.all(t.space.md),
        decoration: BoxDecoration(
          color: t.cardMuted,
          borderRadius: BorderRadius.circular(t.radii.button),
        ),
        child: Row(
          children: [
            Container(
              width: AppSpacing.s32,
              height: AppSpacing.s32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: t.card,
                borderRadius: BorderRadius.circular(t.radii.iconTile),
              ),
              child: Icon(icon, size: AppSpacing.s18, color: t.textSecondary),
            ),
            SizedBox(width: t.space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: t.text.bodyStrong),
                  SizedBox(height: t.space.xxxs),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.text.caption,
                  ),
                ],
              ),
            ),
            SizedBox(width: t.space.sm),
            Icon(
              Icons.chevron_right_rounded,
              size: AppSpacing.s20,
              color: t.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}
