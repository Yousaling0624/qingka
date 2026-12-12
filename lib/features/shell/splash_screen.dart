import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
import '../../core/widgets/app_card.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  color: t.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.eco_rounded, size: 42, color: t.accentStrong),
              ),
              SizedBox(height: t.space.xxl),
              Text('轻卡', style: t.text.display.copyWith(letterSpacing: 2)),
              SizedBox(height: t.space.xs),
              Text(
                '把每天的热量，变轻一点',
                style: t.text.subtitle.copyWith(letterSpacing: 0.6),
              ),
              SizedBox(height: t.space.xxl + t.space.md),
              SizedBox(
                width: 118,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(t.radii.pill),
                  child: LinearProgressIndicator(
                    minHeight: 3,
                    backgroundColor: t.divider,
                    valueColor: AlwaysStoppedAnimation<Color>(t.accentStrong),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class GateErrorScreen extends StatelessWidget {
  const GateErrorScreen({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(t.space.xxl + t.space.xxs),
            child: AppCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    color: t.warningStrong,
                    size: 38,
                  ),
                  SizedBox(height: t.space.md),
                  Text('初始化失败', style: t.text.section),
                  SizedBox(height: t.space.sm),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: t.text.caption,
                  ),
                  SizedBox(height: t.space.lg),
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('重试'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
