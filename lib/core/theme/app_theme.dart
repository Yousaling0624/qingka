import 'package:flutter/material.dart';

class AppColors {
  static const bg = Color(0xFF060A09);
  static const bg2 = Color(0xFF0A1210);
  static const bg3 = Color(0xFF07110D);
  static const surface = Color(0xFF111B18);
  static const sheet = Color(0xFF0D1613);
  static const snack = Color(0xFF1B2A25);
  static const snackLight = Color(0xFF263A33);
  static const mint = Color(0xFF6EF3C0);
  static const mintDeep = Color(0xFF2ED3A0);
  static const onMint = Color(0xFF04241A);
  static const orange = Color(0xFFFFB067);
  static const onOrange = Color(0xFF2A1604);
  static const red = Color(0xFFFF6B6B);
  static const focus = Color(0xFF4C7BFF);
  static const blue = Color(0xFF7FB2FF);
  static const pink = Color(0xFFFF8FA3);
  static const yellow = Color(0xFFFFD166);
  static const purple = Color(0xFFB8A1FF);
  static const sky = Color(0xFF9ED8FF);
  static const text = Color(0xFFF1F7F4);
  static const muted = Color(0xFF93A39D);
  static const stroke = Color(0x22FFFFFF);

  static const lightBg = Color(0xFFF2F7F4);
  static const lightBg2 = Color(0xFFEAF4EF);
  static const lightBg3 = Color(0xFFF7F3EC);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightText = Color(0xFF10201A);
  static const lightMuted = Color(0xFF61736C);
}

/// Typography scale. Values mirror the current design exactly so adopting
/// these tokens does not change rendering.
abstract final class AppFontSizes {
  static const s9 = 9.0;
  static const s9_5 = 9.5;
  static const s10 = 10.0;
  static const s10_5 = 10.5;
  static const s11 = 11.0;
  static const s11_5 = 11.5;
  static const s12 = 12.0;
  static const s13 = 13.0;
  static const s14 = 14.0;
  static const s15 = 15.0;
  static const s16 = 16.0;
  static const s17 = 17.0;
  static const s18 = 18.0;
  static const s19 = 19.0;
  static const s20 = 20.0;
  static const s21 = 21.0;
  static const s22 = 22.0;
  static const s24 = 24.0;
  static const s25 = 25.0;
  static const s28 = 28.0;
  static const s30 = 30.0;
  static const s38 = 38.0;
  static const s40 = 40.0;
  static const s46 = 46.0;
  static const s50 = 50.0;
}

/// Spacing scale used by padding, gaps and insets.
abstract final class AppSpacing {
  static const s0 = 0.0;
  static const s2 = 2.0;
  static const s3 = 3.0;
  static const s4 = 4.0;
  static const s5 = 5.0;
  static const s6 = 6.0;
  static const s7 = 7.0;
  static const s8 = 8.0;
  static const s9 = 9.0;
  static const s10 = 10.0;
  static const s11 = 11.0;
  static const s12 = 12.0;
  static const s13 = 13.0;
  static const s14 = 14.0;
  static const s15 = 15.0;
  static const s16 = 16.0;
  static const s17 = 17.0;
  static const s18 = 18.0;
  static const s20 = 20.0;
  static const s22 = 22.0;
  static const s24 = 24.0;
  static const s26 = 26.0;
  static const s28 = 28.0;
  static const s32 = 32.0;
  static const s34 = 34.0;
  static const s132 = 132.0;
}

/// Corner radius scale.
abstract final class AppRadii {
  static const r3 = 3.0;
  static const r4 = 4.0;
  static const r9 = 9.0;
  static const r10 = 10.0;
  static const r11 = 11.0;
  static const r12 = 12.0;
  static const r14 = 14.0;
  static const r16 = 16.0;
  static const r18 = 18.0;
  static const r19 = 19.0;
  static const r20 = 20.0;
  static const r22 = 22.0;
  static const r24 = 24.0;
  static const r26 = 26.0;
  static const r28 = 28.0;
  static const r30 = 30.0;
  static const r32 = 32.0;
  static const r99 = 99.0;
  static const r999 = 999.0;
}

class AppTheme {
  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: AppColors.mint,
      onPrimary: AppColors.onMint,
      secondary: AppColors.orange,
      onSecondary: AppColors.onOrange,
      surface: AppColors.surface,
      onSurface: AppColors.text,
      error: AppColors.red,
    );
    return _base(scheme, AppColors.bg, AppColors.text);
  }

  static ThemeData _base(ColorScheme scheme, Color scaffold, Color text) {
    final isDark = scheme.brightness == Brightness.dark;
    final base = ThemeData(
      useMaterial3: true,
      brightness: scheme.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffold,
    );
    final textTheme = base.textTheme.apply(
      bodyColor: text,
      displayColor: text,
      fontFamilyFallback: const [
        'Noto Sans CJK SC',
        'Source Han Sans SC',
        'PingFang SC',
        'Microsoft YaHei',
      ],
    );
    return base.copyWith(
      textTheme: textTheme.copyWith(
        displayLarge: textTheme.displayLarge?.copyWith(
          fontWeight: FontWeight.w800,
          letterSpacing: -2,
        ),
        displayMedium: textTheme.displayMedium?.copyWith(
          fontWeight: FontWeight.w800,
          letterSpacing: -1.5,
        ),
        headlineMedium: textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
        ),
        titleLarge: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        titleMedium: textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: textTheme.bodyMedium?.copyWith(height: 1.45),
        labelLarge: textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: text,
          fontWeight: FontWeight.w700,
        ),
        iconTheme: IconThemeData(color: text),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark
            ? Colors.white.withValues(alpha: 0.055)
            : Colors.black.withValues(alpha: 0.035),
        hintStyle: TextStyle(
          color: isDark ? AppColors.muted : AppColors.lightMuted,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.s16,
          vertical: AppSpacing.s14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.r18),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.r18),
          borderSide: BorderSide(
            color: isDark ? AppColors.stroke : Colors.black12,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.r18),
          borderSide: BorderSide(color: scheme.primary, width: 1.2),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: isDark ? Colors.white10 : Colors.black12,
        thickness: 1,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? AppColors.snack : AppColors.snackLight,
        contentTextStyle: const TextStyle(color: Colors.white),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.r16),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.r18),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.r18),
          ),
          side: BorderSide(color: isDark ? Colors.white24 : Colors.black12),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.black12,
        side: BorderSide(color: isDark ? AppColors.stroke : Colors.black12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.r14),
        ),
        labelStyle: TextStyle(
          color: isDark ? AppColors.text : AppColors.lightText,
          fontWeight: FontWeight.w600,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        modalBarrierColor: Colors.black.withValues(alpha: 0.55),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: isDark ? AppColors.surface : Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.r28),
        ),
      ),
    );
  }
}
