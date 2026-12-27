import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/services/notification_health_service.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/glass.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/floating_nav_bar.dart';
import '../home/home_screen.dart';
import '../log/log_screen.dart';
import '../settings/settings_screen.dart';
import '../trends/trends_screen.dart';
import 'camera_quick_sheet.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  int _index = 0;

  /// Built once so switching tabs only changes [IndexedStack.index] instead
  /// of handing every tab a fresh widget instance (which would rebuild all
  /// four tab subtrees on each tab switch).
  late final List<Widget> _pages = [
    HomeScreen(onOpenLog: () => setState(() => _index = 1)),
    const LogScreen(),
    const TrendsScreen(),
    const SettingsScreen(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // The user may have granted notification access or opened Health Connect
    // while the app was in the background.
    ref.invalidate(notificationHealthStateProvider);
    ref.invalidate(todayHealthProvider);
    ref.invalidate(healthStatusProvider);
    ref.invalidate(sevenDayAverageProvider);
    ref.invalidate(daySummariesProvider);
  }

  void _openCamera() {
    final now = ref.read(clockProvider)();
    final meal = mealTypeForTime(now);
    final day = startOfDay(now).toIso8601String().split('T').first;
    context.push('/photo?meal=$meal&day=$day&source=camera');
  }

  Future<void> _showCameraMenu() async {
    final now = ref.read(clockProvider)();
    final meal = mealTypeForTime(now);
    final day = startOfDay(now).toIso8601String().split('T').first;
    await showAppSheet<void>(
      context,
      CameraQuickSheet(
        mealType: meal,
        onCamera: _openCamera,
        onGallery: () =>
            context.push('/photo?meal=$meal&day=$day&source=gallery'),
        onText: () => context.push('/add-food?meal=$meal&day=$day'),
        onScan: () => context.push('/scan?meal=$meal&day=$day'),
        onDescribe: () => context.push('/describe?meal=$meal&day=$day'),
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
    ref.listen<AsyncValue<NotificationHealthState>>(
      notificationHealthStateProvider,
      (previous, next) {
        final state = next.value;
        if (state == null) return;
        if (previous?.value?.signature == state.signature) return;
        // A health notification arrived while the app was open: refresh the
        // home budget and the trends summary without waiting for a pull.
        ref.invalidate(todayHealthProvider);
        ref.invalidate(sevenDayAverageProvider);
        ref.invalidate(daySummariesProvider);
      },
    );

    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        body: _TabTransition(
          index: _index,
          child: IndexedStack(index: _index, children: _pages),
        ),
        bottomNavigationBar: FloatingNavBar(
          index: _index,
          onSelect: (value) => setState(() => _index = value),
          // Tapping the centre button opens the quick-log sheet (camera is the
          // primary action inside); long-press remains a shortcut straight to
          // the camera for regular users.
          onCameraTap: _showCameraMenu,
          onCameraLongPress: _openCamera,
        ),
      ),
    );
  }
}

/// Fades and lifts the newly selected root tab into place.
///
/// The [IndexedStack] keeps every tab alive, so this animates the stack as a
/// whole instead of rebuilding pages: scroll offsets and in-progress form
/// state survive a tab switch.
class _TabTransition extends StatefulWidget {
  const _TabTransition({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<_TabTransition> createState() => _TabTransitionState();
}

class _TabTransitionState extends State<_TabTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.page,
    value: 1,
  );
  late final Animation<double> _opacity = Tween<double>(
    begin: 0.82,
    end: 1,
  ).animate(CurvedAnimation(parent: _controller, curve: AppMotion.easeOut));
  late final Animation<Offset> _offset =
      Tween<Offset>(begin: const Offset(0, 0.012), end: Offset.zero).animate(
        CurvedAnimation(parent: _controller, curve: AppMotion.easeOutCubic),
      );

  @override
  void didUpdateWidget(covariant _TabTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    if (AppMotion.reduce(context)) {
      _controller.value = 1;
      return;
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(position: _offset, child: widget.child),
    );
  }
}
