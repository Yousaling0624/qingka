import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 92,
                height: 92,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppColors.mint, AppColors.mintDeep],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.mint.withValues(alpha: 0.28),
                      blurRadius: 36,
                      offset: const Offset(0, 14),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.eco_rounded,
                  size: 44,
                  color: AppColors.onMint,
                ),
              ),
              const SizedBox(height: AppSpacing.s22),
              const GradientText(
                '轻卡',
                style: TextStyle(
                  fontSize: AppFontSizes.s40,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2,
                ),
                colors: [AppColors.mint, AppColors.orange],
              ),
              const SizedBox(height: AppSpacing.s8),
              Text(
                '把每天的热量，变轻一点',
                style: TextStyle(
                  fontSize: AppFontSizes.s13,
                  color: AppColors.muted.withValues(alpha: 0.9),
                  letterSpacing: 0.6,
                ),
              ),
              const SizedBox(height: AppSpacing.s34),
              SizedBox(
                width: 118,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.r99),
                  child: const LinearProgressIndicator(
                    minHeight: 3,
                    backgroundColor: AppColors.stroke,
                    valueColor: AlwaysStoppedAnimation<Color>(AppColors.mint),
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
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.s28),
            child: GlassCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: AppColors.orange,
                    size: 38,
                  ),
                  const SizedBox(height: AppSpacing.s14),
                  const Text(
                    '初始化失败',
                    style: TextStyle(
                      fontSize: AppFontSizes.s18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s8),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: AppFontSizes.s12,
                      color: AppColors.muted,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s18),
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
