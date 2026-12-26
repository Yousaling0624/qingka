import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/models/models.dart';
import 'core/providers.dart';
import 'core/router.dart';
import 'core/services/home_widget_service.dart';
import 'core/theme/app_motion.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/glass.dart';

class QingKaApp extends ConsumerStatefulWidget {
  const QingKaApp({super.key});

  @override
  ConsumerState<QingKaApp> createState() => _QingKaAppState();
}

class _QingKaAppState extends ConsumerState<QingKaApp>
    with WidgetsBindingObserver {
  Timer? _autoSyncTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoSyncTimer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => _autoSync(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncReminders();
      _syncWidget();
      _autoSync();
    });
  }

  @override
  void dispose() {
    _autoSyncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _autoSync();
  }

  Future<void> _autoSync() async {
    try {
      await ref.read(seedProvider.future);
    } catch (_) {
      // Seeding failures are surfaced by the startup gate; sync can still try.
    }
    if (!mounted) return;
    await ref.read(webDavSyncProvider.notifier).syncNow(manual: false);
  }

  void _syncReminders() {
    final settings = ref.read(reminderSettingsProvider);
    final plan = ref.read(fastingPlanProvider);
    unawaited(
      ref
          .read(reminderSyncProvider.notifier)
          .sync(settings: settings, fastingPlan: plan),
    );
  }

  void _syncWidget() {
    final payload = ref.read(homeWidgetPayloadProvider);
    if (payload == null) return;
    unawaited(ref.read(homeWidgetServiceProvider).update(payload));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<Map<String, String>>>(settingsProvider, (_, next) {
      final reduce = next.value?[SettingsKeys.reduceGlass] == 'true';
      reduceGlassNotifier.value = reduce;
    });
    ref.listen<String>(reminderSignatureProvider, (_, _) => _syncReminders());
    ref.listen<HomeWidgetPayload?>(homeWidgetPayloadProvider, (_, next) {
      if (next != null) {
        unawaited(ref.read(homeWidgetServiceProvider).update(next));
      }
    });

    final prefs = ref.watch(uiPreferencesProvider);

    return MaterialApp.router(
      title: '轻卡',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(seed: prefs.accentSeed),
      darkTheme: AppTheme.dark(seed: prefs.accentSeed),
      themeMode: prefs.themeMode,
      themeAnimationDuration: AppMotion.theme,
      themeAnimationCurve: AppMotion.easeOut,
      scrollBehavior: const AppScrollBehavior(),
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) {
        final brightness = Theme.of(context).brightness;
        final isDark = brightness == Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
            systemNavigationBarColor: Theme.of(context).scaffoldBackgroundColor,
            systemNavigationBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
            systemNavigationBarDividerColor: Colors.transparent,
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
