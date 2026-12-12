import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'accent_palette.dart';
import 'app_tokens.dart';

export 'accent_palette.dart';
export 'app_tokens.dart';

/// Light is the default product theme. Dark is a fully functional placeholder
/// built from the same token set, so the two modes stay structurally identical.
class AppTheme {
  static ThemeData light({Color? seed, AccentPalette? palette}) {
    final resolved = AccentPalette.fromSeed(
      palette?.seed ?? seed ?? AccentPalette.defaultSeed,
      surface: AppTokens.lightCard,
      brightness: Brightness.light,
    );
    return _build(AppTokens.light(resolved));
  }

  static ThemeData dark({Color? seed, AccentPalette? palette}) {
    final resolved = AccentPalette.fromSeed(
      palette?.seed ?? seed ?? AccentPalette.defaultSeed,
      surface: AppTokens.darkCard,
      brightness: Brightness.dark,
    );
    return _build(AppTokens.dark(resolved));
  }

  static ThemeData _build(AppTokens t) {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: t.accent,
          brightness: t.brightness,
        ).copyWith(
          primary: t.accentStrong,
          onPrimary: t.onAccent,
          primaryContainer: t.accentSoft,
          onPrimaryContainer: t.accentStrong,
          secondary: t.accent,
          onSecondary: t.onAccent,
          secondaryContainer: t.accentSoft,
          onSecondaryContainer: t.accentStrong,
          surface: t.card,
          onSurface: t.textPrimary,
          surfaceContainerHighest: t.cardMuted,
          onSurfaceVariant: t.textSecondary,
          outline: t.divider,
          outlineVariant: t.divider,
          error: t.warningStrong,
          onError: Colors.white,
          surfaceTint: Colors.transparent,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: t.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: t.background,
      canvasColor: t.background,
      dividerColor: t.divider,
      extensions: [t],
    );

    final applied = base.textTheme.apply(
      bodyColor: t.textPrimary,
      displayColor: t.textPrimary,
      fontFamilyFallback: const [
        'Noto Sans CJK SC',
        'Source Han Sans SC',
        'PingFang SC',
        'Microsoft YaHei',
      ],
    );

    final textTheme = applied.copyWith(
      displayLarge: t.text.display,
      displayMedium: t.text.pageTitle,
      displaySmall: t.text.pageTitle,
      headlineLarge: t.text.display,
      headlineMedium: t.text.pageTitle,
      headlineSmall: t.text.section,
      titleLarge: t.text.section,
      titleMedium: t.text.cardTitle,
      titleSmall: t.text.subtitle,
      bodyLarge: t.text.body,
      bodyMedium: t.text.body,
      bodySmall: t.text.caption,
      labelLarge: t.text.button,
      labelMedium: t.text.captionStrong,
      labelSmall: t.text.caption,
    );

    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(t.radii.small),
      borderSide: BorderSide(color: t.divider),
    );
    final focusedBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(t.radii.small),
      borderSide: BorderSide(color: t.accentStrong, width: 1.4),
    );
    final borderless = OutlineInputBorder(
      borderRadius: BorderRadius.circular(t.radii.small),
      borderSide: BorderSide.none,
    );

    return base.copyWith(
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      extensions: [t],
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: t.text.section,
        iconTheme: IconThemeData(color: t.textPrimary, size: 22),
        actionsIconTheme: IconThemeData(color: t.textPrimary, size: 22),
      ),
      iconTheme: IconThemeData(color: t.textPrimary, size: 22),
      dividerTheme: DividerThemeData(
        color: t.divider,
        thickness: 0.5,
        space: 0.5,
      ),
      // Pushed pages keep the platform's edge-swipe back gesture on iOS.
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: ZoomPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: t.cardMuted,
        hintStyle: t.text.caption,
        labelStyle: t.text.caption,
        floatingLabelStyle: t.text.caption.copyWith(color: t.accentStrong),
        helperStyle: t.text.caption,
        errorStyle: t.text.caption.copyWith(color: t.warningStrong),
        constraints: const BoxConstraints(minHeight: AppMetrics.inputRowHeight),
        contentPadding: EdgeInsets.symmetric(
          horizontal: t.space.lg,
          vertical: t.space.md,
        ),
        border: borderless,
        enabledBorder: inputBorder,
        focusedBorder: focusedBorder,
        errorBorder: inputBorder.copyWith(
          borderSide: BorderSide(color: t.warningStrong),
        ),
        focusedErrorBorder: focusedBorder.copyWith(
          borderSide: BorderSide(color: t.warningStrong, width: 1.4),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, AppMetrics.primaryButtonHeight),
          backgroundColor: t.accentStrong,
          foregroundColor: t.onAccent,
          disabledBackgroundColor: t.divider,
          disabledForegroundColor: t.textTertiary,
          textStyle: t.text.button,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(t.radii.button),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, AppMetrics.primaryButtonHeight),
          foregroundColor: t.textPrimary,
          side: BorderSide(color: t.divider),
          textStyle: t.text.button,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(t.radii.button),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: t.accentStrong,
          textStyle: t.text.link.copyWith(color: t.accentStrong),
          minimumSize: const Size(0, 36),
          padding: EdgeInsets.symmetric(horizontal: t.space.sm),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(t.radii.small),
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return t.accentStrong;
          return t.switchOff;
        }),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: t.accentStrong,
        inactiveTrackColor: t.switchOff,
        thumbColor: t.accentStrong,
        overlayColor: t.accentSoft,
        trackHeight: 4,
        showValueIndicator: ShowValueIndicator.onlyForDiscrete,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return t.card;
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return t.textPrimary;
            return t.textSecondary;
          }),
          side: WidgetStatePropertyAll(BorderSide(color: t.divider)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(t.radii.small),
            ),
          ),
          textStyle: WidgetStatePropertyAll(t.text.bodyStrong),
          iconColor: WidgetStatePropertyAll(t.textSecondary),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: t.cardMuted,
        side: BorderSide.none,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(t.radii.pill),
        ),
        labelStyle: t.text.captionStrong,
        padding: EdgeInsets.symmetric(
          horizontal: t.space.md,
          vertical: t.space.xs,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: t.isDark ? t.cardMuted : t.textPrimary,
        contentTextStyle: t.text.body.copyWith(
          color: t.isDark ? t.textPrimary : Colors.white,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(t.radii.small),
        ),
        insetPadding: EdgeInsets.all(t.space.page),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        modalBarrierColor: Colors.black.withValues(alpha: 0.42),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: t.card,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: t.text.section,
        contentTextStyle: t.text.body,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(t.radii.sheet),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: t.accentStrong,
        linearTrackColor: t.divider,
        circularTrackColor: t.divider,
      ),
      splashColor: t.accent.withValues(alpha: 0.08),
      highlightColor: t.accent.withValues(alpha: 0.04),
    );
  }
}
