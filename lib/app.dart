import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/models/models.dart';
import 'core/providers.dart';
import 'core/router.dart';
import 'core/theme/app_motion.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/glass.dart';

class QingKaApp extends ConsumerWidget {
  const QingKaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<AsyncValue<Map<String, String>>>(settingsProvider, (_, next) {
      final reduce = next.value?[SettingsKeys.reduceGlass] == 'true';
      reduceGlassNotifier.value = reduce;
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
