import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../onboarding/onboarding_screen.dart';
import 'app_shell.dart';
import 'splash_screen.dart';

class RootGate extends ConsumerStatefulWidget {
  const RootGate({super.key});

  @override
  ConsumerState<RootGate> createState() => _RootGateState();
}

class _RootGateState extends ConsumerState<RootGate> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(localModelProvider.notifier).initialize());
    });
  }

  @override
  Widget build(BuildContext context) {
    final seed = ref.watch(seedProvider);
    final profile = ref.watch(profileProvider);

    if (seed.isLoading) return const SplashScreen();
    if (seed.hasError) {
      return GateErrorScreen(
        message: '本地食物库初始化失败：${seed.error}',
        onRetry: () => ref.invalidate(seedProvider),
      );
    }
    if (profile.hasError) {
      return GateErrorScreen(
        message: '读取个人资料失败：${profile.error}',
        onRetry: () => ref.invalidate(profileProvider),
      );
    }

    final value = profile.value;
    if (value == null) {
      if (profile.isLoading) return const SplashScreen();
      return const OnboardingScreen();
    }
    if (!value.onboardingDone) return const OnboardingScreen();
    return const AppShell();
  }
}
