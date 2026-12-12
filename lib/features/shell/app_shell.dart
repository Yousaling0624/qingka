import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/common.dart';
import '../home/home_screen.dart';
import '../log/log_screen.dart';
import '../settings/settings_screen.dart';
import '../trends/trends_screen.dart';
import 'camera_quick_sheet.dart';
import 'glass_bottom_nav.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  int _index = 0;

  String get _meal => mealTypeForTime(DateTime.now());

  String get _day =>
      startOfDay(DateTime.now()).toIso8601String().split('T').first;

  void _openCamera() {
    context.push('/photo?meal=$_meal&day=$_day&source=camera');
  }

  Future<void> _showCameraMenu() async {
    await showGlassSheet<void>(
      context,
      CameraQuickSheet(
        mealType: _meal,
        onCamera: _openCamera,
        onGallery: () =>
            context.push('/photo?meal=$_meal&day=$_day&source=gallery'),
        onText: () => context.push('/add-food?meal=$_meal&day=$_day'),
        onScan: () => showAppSnack(context, '扫码识别还在开发中，先用拍照或相册吧'),
        onManual: () => context.push('/food/new'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<DateTime>>(nowProvider, (_, next) {
      final now = next.value;
      if (now != null) {
        ref.read(selectedDayProvider.notifier).rollOver(now);
      }
    });

    final pages = [
      HomeScreen(onOpenLog: () => setState(() => _index = 1)),
      const LogScreen(),
      const TrendsScreen(),
      const SettingsScreen(),
    ];

    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        body: SafeArea(
          bottom: false,
          child: IndexedStack(index: _index, children: pages),
        ),
        bottomNavigationBar: GlassBottomNav(
          index: _index,
          onSelect: (value) => setState(() => _index = value),
          onCameraTap: _openCamera,
          onCameraLongPress: _showCameraMenu,
        ),
      ),
    );
  }
}
