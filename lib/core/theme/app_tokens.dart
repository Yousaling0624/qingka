import 'package:flutter/material.dart';

import 'accent_palette.dart';

/// Semantic design tokens for 轻卡.
///
/// This file is the only place in the UI allowed to contain literal colors,
/// shadows or component metrics. Pages must read values through
/// `context.tokens` so accent/theme changes are applied consistently.
@immutable
class AppTokens extends ThemeExtension<AppTokens> {
  const AppTokens({
    required this.brightness,
    required this.background,
    required this.card,
    required this.cardMuted,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.divider,
    required this.accent,
    required this.accentStrong,
    required this.accentSoft,
    required this.onAccent,
    required this.protein,
    required this.carbs,
    required this.fat,
    required this.sodium,
    required this.warning,
    required this.warningStrong,
    required this.warningSoft,
    required this.glass,
    required this.glassBorder,
    required this.switchOff,
    required this.navUnselected,
    required this.text,
    required this.space,
    required this.radii,
    required this.shadows,
  });

  final Brightness brightness;

  final Color background;
  final Color card;
  final Color cardMuted;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color divider;

  final Color accent;
  final Color accentStrong;
  final Color accentSoft;
  final Color onAccent;

  final Color protein;
  final Color carbs;
  final Color fat;
  final Color sodium;

  final Color warning;
  final Color warningStrong;
  final Color warningSoft;

  final Color glass;
  final Color glassBorder;
  final Color switchOff;
  final Color navUnselected;

  final AppTextStyles text;
  final AppSpace space;
  final AppRadius radii;
  final AppShadows shadows;

  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color darkCard = Color(0xFF151F1C);

  factory AppTokens.light(AccentPalette palette) {
    const card = lightCard;
    const warning = Color(0xFFE8845C);
    final warningStrong = AccentPalette.ensureContrast(warning, card, 4.5);
    return AppTokens(
      brightness: Brightness.light,
      background: const Color(0xFFF4F7F6),
      card: card,
      cardMuted: const Color(0xFFF2F6F5),
      textPrimary: const Color(0xFF16211F),
      textSecondary: const Color(0xFF5B6B67),
      // Decorative only. Body copy uses textSecondary to keep >= 4.5:1.
      textTertiary: const Color(0xFF93A19D),
      divider: const Color(0xFFE6ECEA),
      accent: palette.accent,
      accentStrong: palette.accentStrong,
      accentSoft: palette.accentSoft,
      onAccent: palette.onAccent,
      protein: const Color(0xFF5B8DEF),
      carbs: const Color(0xFFEDB44C),
      fat: const Color(0xFFA78BDA),
      sodium: const Color(0xFF9AA6A2),
      warning: warning,
      warningStrong: warningStrong,
      warningSoft: Color.alphaBlend(warning.withValues(alpha: 0.12), card),
      glass: Colors.white.withValues(alpha: 0.72),
      glassBorder: Colors.black.withValues(alpha: 0.06),
      switchOff: const Color(0xFFD5DEDB),
      navUnselected: const Color(0xFF5B6B67),
      text: AppTextStyles.light(
        primary: const Color(0xFF16211F),
        secondary: const Color(0xFF5B6B67),
        accentStrong: palette.accentStrong,
      ),
      space: const AppSpace(),
      radii: const AppRadius(),
      shadows: AppShadows.light(palette.accentStrong),
    );
  }

  factory AppTokens.dark(AccentPalette palette) {
    const card = darkCard;
    const warning = Color(0xFFF09A72);
    final warningStrong = AccentPalette.ensureContrast(warning, card, 4.5);
    return AppTokens(
      brightness: Brightness.dark,
      background: const Color(0xFF0E1513),
      card: card,
      cardMuted: const Color(0xFF1B2723),
      textPrimary: const Color(0xFFF1F7F4),
      textSecondary: const Color(0xFFA9B8B3),
      textTertiary: const Color(0xFF7E8D88),
      divider: const Color(0xFF2A3732),
      accent: palette.accent,
      accentStrong: palette.accentStrong,
      accentSoft: palette.accentSoft,
      onAccent: palette.onAccent,
      protein: const Color(0xFF7FA8F5),
      carbs: const Color(0xFFF0C56A),
      fat: const Color(0xFFBBA6E6),
      sodium: const Color(0xFFADB8B4),
      warning: warning,
      warningStrong: warningStrong,
      warningSoft: Color.alphaBlend(warning.withValues(alpha: 0.16), card),
      glass: card.withValues(alpha: 0.84),
      glassBorder: Colors.white.withValues(alpha: 0.10),
      switchOff: const Color(0xFF3A4743),
      navUnselected: const Color(0xFFA9B8B3),
      text: AppTextStyles.dark(
        primary: const Color(0xFFF1F7F4),
        secondary: const Color(0xFFA9B8B3),
        accentStrong: palette.accentStrong,
      ),
      space: const AppSpace(),
      radii: const AppRadius(),
      shadows: AppShadows.dark(palette.accentStrong),
    );
  }

  static AppTokens of(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<AppTokens>();
    if (tokens != null) return tokens;
    // Keeps isolated widget tests and previews usable without a full app.
    return AppTokens.light(
      AccentPalette.fromSeed(AccentPalette.defaultSeed, surface: lightCard),
    );
  }

  /// ClipRRect-free track color for gauges and macro bars.
  Color trackOf(Color color) =>
      Color.alphaBlend(color.withValues(alpha: 0.12), card);

  bool get isDark => brightness == Brightness.dark;

  @override
  AppTokens copyWith({
    Brightness? brightness,
    Color? background,
    Color? card,
    Color? cardMuted,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? divider,
    Color? accent,
    Color? accentStrong,
    Color? accentSoft,
    Color? onAccent,
    Color? protein,
    Color? carbs,
    Color? fat,
    Color? sodium,
    Color? warning,
    Color? warningStrong,
    Color? warningSoft,
    Color? glass,
    Color? glassBorder,
    Color? switchOff,
    Color? navUnselected,
    AppTextStyles? text,
    AppSpace? space,
    AppRadius? radii,
    AppShadows? shadows,
  }) {
    return AppTokens(
      brightness: brightness ?? this.brightness,
      background: background ?? this.background,
      card: card ?? this.card,
      cardMuted: cardMuted ?? this.cardMuted,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      divider: divider ?? this.divider,
      accent: accent ?? this.accent,
      accentStrong: accentStrong ?? this.accentStrong,
      accentSoft: accentSoft ?? this.accentSoft,
      onAccent: onAccent ?? this.onAccent,
      protein: protein ?? this.protein,
      carbs: carbs ?? this.carbs,
      fat: fat ?? this.fat,
      sodium: sodium ?? this.sodium,
      warning: warning ?? this.warning,
      warningStrong: warningStrong ?? this.warningStrong,
      warningSoft: warningSoft ?? this.warningSoft,
      glass: glass ?? this.glass,
      glassBorder: glassBorder ?? this.glassBorder,
      switchOff: switchOff ?? this.switchOff,
      navUnselected: navUnselected ?? this.navUnselected,
      text: text ?? this.text,
      space: space ?? this.space,
      radii: radii ?? this.radii,
      shadows: shadows ?? this.shadows,
    );
  }

  @override
  AppTokens lerp(covariant AppTokens? other, double t) {
    if (other == null) return this;
    return AppTokens(
      brightness: t < 0.5 ? brightness : other.brightness,
      background: Color.lerp(background, other.background, t)!,
      card: Color.lerp(card, other.card, t)!,
      cardMuted: Color.lerp(cardMuted, other.cardMuted, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentStrong: Color.lerp(accentStrong, other.accentStrong, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      protein: Color.lerp(protein, other.protein, t)!,
      carbs: Color.lerp(carbs, other.carbs, t)!,
      fat: Color.lerp(fat, other.fat, t)!,
      sodium: Color.lerp(sodium, other.sodium, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningStrong: Color.lerp(warningStrong, other.warningStrong, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      glass: Color.lerp(glass, other.glass, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      switchOff: Color.lerp(switchOff, other.switchOff, t)!,
      navUnselected: Color.lerp(navUnselected, other.navUnselected, t)!,
      text: AppTextStyles.lerp(text, other.text, t),
      space: t < 0.5 ? space : other.space,
      radii: t < 0.5 ? radii : other.radii,
      shadows: AppShadows.lerp(shadows, other.shadows, t),
    );
  }
}

extension AppTokensContext on BuildContext {
  AppTokens get tokens => AppTokens.of(this);
}

/// Typography roles used by the redesigned surfaces.
///
/// Body copy is 14sp, supporting copy is 12sp. Numbers use tabular figures so
/// counters do not jump while values animate.
@immutable
class AppTextStyles {
  const AppTextStyles({
    required this.display,
    required this.pageTitle,
    required this.section,
    required this.cardTitle,
    required this.subtitle,
    required this.body,
    required this.bodyStrong,
    required this.caption,
    required this.captionStrong,
    required this.link,
    required this.numberHero,
    required this.numberLarge,
    required this.number,
    required this.numberSmall,
    required this.button,
    required this.nav,
  });

  final TextStyle display;
  final TextStyle pageTitle;
  final TextStyle section;
  final TextStyle cardTitle;
  final TextStyle subtitle;
  final TextStyle body;
  final TextStyle bodyStrong;
  final TextStyle caption;
  final TextStyle captionStrong;
  final TextStyle link;
  final TextStyle numberHero;
  final TextStyle numberLarge;
  final TextStyle number;
  final TextStyle numberSmall;
  final TextStyle button;
  final TextStyle nav;

  static const _tabular = [FontFeature.tabularFigures()];

  factory AppTextStyles.light({
    required Color primary,
    required Color secondary,
    required Color accentStrong,
  }) {
    return AppTextStyles(
      display: TextStyle(
        fontSize: 40,
        height: 1.1,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.8,
        color: primary,
      ),
      pageTitle: TextStyle(
        fontSize: 28,
        height: 1.15,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.6,
        color: primary,
      ),
      section: TextStyle(
        fontSize: 18,
        height: 1.25,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: primary,
      ),
      cardTitle: TextStyle(
        fontSize: 16,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: primary,
      ),
      subtitle: TextStyle(
        fontSize: 13,
        height: 1.4,
        fontWeight: FontWeight.w500,
        color: secondary,
      ),
      body: TextStyle(
        fontSize: 14,
        height: 1.5,
        fontWeight: FontWeight.w400,
        color: primary,
      ),
      bodyStrong: TextStyle(
        fontSize: 14,
        height: 1.4,
        fontWeight: FontWeight.w600,
        color: primary,
      ),
      caption: TextStyle(
        fontSize: 12,
        height: 1.45,
        fontWeight: FontWeight.w400,
        color: secondary,
      ),
      captionStrong: TextStyle(
        fontSize: 12,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: secondary,
      ),
      link: TextStyle(
        fontSize: 13,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: accentStrong,
      ),
      numberHero: TextStyle(
        fontSize: 34,
        height: 1.1,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.8,
        fontFeatures: _tabular,
        color: primary,
      ),
      numberLarge: TextStyle(
        fontSize: 24,
        height: 1.2,
        fontWeight: FontWeight.w600,
        fontFeatures: _tabular,
        color: primary,
      ),
      number: TextStyle(
        fontSize: 16,
        height: 1.3,
        fontWeight: FontWeight.w600,
        fontFeatures: _tabular,
        color: primary,
      ),
      numberSmall: TextStyle(
        fontSize: 13,
        height: 1.3,
        fontWeight: FontWeight.w600,
        fontFeatures: _tabular,
        color: primary,
      ),
      button: TextStyle(
        fontSize: 15,
        height: 1.2,
        fontWeight: FontWeight.w600,
        color: primary,
      ),
      nav: TextStyle(
        fontSize: 12,
        height: 1.2,
        fontWeight: FontWeight.w500,
        color: secondary,
      ),
    );
  }

  factory AppTextStyles.dark({
    required Color primary,
    required Color secondary,
    required Color accentStrong,
  }) => AppTextStyles.light(
    primary: primary,
    secondary: secondary,
    accentStrong: accentStrong,
  );

  static AppTextStyles lerp(AppTextStyles a, AppTextStyles b, double t) {
    return AppTextStyles(
      display: TextStyle.lerp(a.display, b.display, t)!,
      pageTitle: TextStyle.lerp(a.pageTitle, b.pageTitle, t)!,
      section: TextStyle.lerp(a.section, b.section, t)!,
      cardTitle: TextStyle.lerp(a.cardTitle, b.cardTitle, t)!,
      subtitle: TextStyle.lerp(a.subtitle, b.subtitle, t)!,
      body: TextStyle.lerp(a.body, b.body, t)!,
      bodyStrong: TextStyle.lerp(a.bodyStrong, b.bodyStrong, t)!,
      caption: TextStyle.lerp(a.caption, b.caption, t)!,
      captionStrong: TextStyle.lerp(a.captionStrong, b.captionStrong, t)!,
      link: TextStyle.lerp(a.link, b.link, t)!,
      numberHero: TextStyle.lerp(a.numberHero, b.numberHero, t)!,
      numberLarge: TextStyle.lerp(a.numberLarge, b.numberLarge, t)!,
      number: TextStyle.lerp(a.number, b.number, t)!,
      numberSmall: TextStyle.lerp(a.numberSmall, b.numberSmall, t)!,
      button: TextStyle.lerp(a.button, b.button, t)!,
      nav: TextStyle.lerp(a.nav, b.nav, t)!,
    );
  }
}

/// 8pt spacing scale, exposed semantically for new UI code.
@immutable
class AppSpace {
  const AppSpace();

  double get xxxs => 2;
  double get xxs => AppSpacing.s4;
  double get xs => AppSpacing.s6;
  double get sm => AppSpacing.s8;
  double get md => AppSpacing.s12;
  double get lg => AppSpacing.s16;
  double get xl => AppSpacing.s20;
  double get xxl => AppSpacing.s24;
  double get page => AppSpacing.s16;
  double get card => AppSpacing.s16;
  double get gap => AppSpacing.s12;
  double get hairline => 1;
}

@immutable
class AppRadius {
  const AppRadius();

  double get card => AppRadii.r20;
  double get small => AppRadii.r12;
  double get button => AppRadii.r16;
  double get sheet => AppRadii.r28;
  double get pill => AppRadii.r999;
  double get dot => AppRadii.r4;
}

@immutable
class AppShadows {
  const AppShadows({
    required this.card,
    required this.soft,
    required this.nav,
    required this.camera,
  });

  final List<BoxShadow> card;
  final List<BoxShadow> soft;
  final List<BoxShadow> nav;
  final List<BoxShadow> camera;

  factory AppShadows.light(Color accentStrong) {
    return AppShadows(
      card: const [
        BoxShadow(
          color: Color(0x0F142824),
          blurRadius: 16,
          offset: Offset(0, 4),
        ),
        BoxShadow(
          color: Color(0x0A142824),
          blurRadius: 2,
          offset: Offset(0, 1),
        ),
      ],
      soft: const [
        BoxShadow(
          color: Color(0x08142824),
          blurRadius: 8,
          offset: Offset(0, 2),
        ),
      ],
      nav: const [
        BoxShadow(
          color: Color(0x14142824),
          blurRadius: 24,
          offset: Offset(0, 8),
        ),
      ],
      camera: [
        BoxShadow(
          color: accentStrong.withValues(alpha: 0.22),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }

  factory AppShadows.dark(Color accentStrong) {
    return AppShadows(
      card: const [
        BoxShadow(
          color: Color(0x73000000),
          blurRadius: 18,
          offset: Offset(0, 6),
        ),
        BoxShadow(
          color: Color(0x40000000),
          blurRadius: 3,
          offset: Offset(0, 1),
        ),
      ],
      soft: const [
        BoxShadow(
          color: Color(0x4D000000),
          blurRadius: 8,
          offset: Offset(0, 2),
        ),
      ],
      nav: const [
        BoxShadow(
          color: Color(0x8C000000),
          blurRadius: 24,
          offset: Offset(0, 8),
        ),
      ],
      camera: [
        BoxShadow(
          color: accentStrong.withValues(alpha: 0.32),
          blurRadius: 14,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }

  static AppShadows lerp(AppShadows a, AppShadows b, double t) {
    return AppShadows(
      card: _lerpList(a.card, b.card, t),
      soft: _lerpList(a.soft, b.soft, t),
      nav: _lerpList(a.nav, b.nav, t),
      camera: _lerpList(a.camera, b.camera, t),
    );
  }

  static List<BoxShadow> _lerpList(
    List<BoxShadow> a,
    List<BoxShadow> b,
    double t,
  ) {
    final length = a.length > b.length ? a.length : b.length;
    return [
      for (var i = 0; i < length; i++)
        BoxShadow.lerp(
          i < a.length ? a[i] : b[i],
          i < b.length ? b[i] : a[i],
          t,
        )!,
    ];
  }
}

/// Component metrics shared by shell and pages.
abstract final class AppMetrics {
  /// Total visual height of the floating navigation, including the camera
  /// protrusion and the 8dp gap above the system inset.
  static const double bottomNavHeight = 78;
  static const double bottomNavBarHeight = 60;
  static const double bottomNavCameraSize = 56;
  static const double bottomNavProtrusion = 6;
  static const double pageBottomGap = 16;
}

/// Public colors kept for legacy screens and platform glue.
///
/// New code should prefer `context.tokens`. These constants mirror the light
/// token set so untouched screens remain readable after the light-mode switch.
abstract final class AppColors {
  static const bg = Color(0xFFF4F7F6);
  static const bg2 = bg;
  static const bg3 = bg;
  static const surface = Color(0xFFFFFFFF);
  static const sheet = Color(0xFFFFFFFF);
  static const snack = Color(0xFF16211F);
  static const snackLight = Color(0xFFFFFFFF);

  static const mint = Color(0xFF2B9A9A);
  static const mintDeep = Color(0xFF1E6A6A);
  static const onMint = Color(0xFFFFFFFF);

  static const orange = Color(0xFFE8845C);
  static const orangeStrong = Color(0xFFC74D1C);
  static const onOrange = Color(0xFFFFFFFF);
  static const red = Color(0xFFC74D1C);

  static const focus = Color(0xFF5B8DEF);
  static const blue = Color(0xFF5B8DEF);
  static const pink = Color(0xFFE8845C);
  static const yellow = Color(0xFFEDB44C);
  static const purple = Color(0xFFA78BDA);
  static const sky = Color(0xFF5B8DEF);

  static const text = Color(0xFF16211F);
  static const muted = Color(0xFF5B6B67);
  static const faint = Color(0xFF93A19D);
  static const stroke = Color(0xFFE6ECEA);
  static const fill = Color(0xFFF2F6F5);
  static const switchOff = Color(0xFFD5DEDB);

  // Light aliases used by screens written before the light theme existed.
  static const lightBg = bg;
  static const lightBg2 = bg;
  static const lightBg3 = bg;
  static const lightSurface = surface;
  static const lightText = text;
  static const lightMuted = muted;
}

/// Legacy type scale, retained for untouched secondary screens.
///
/// New UI code must use [AppTextStyles]; body copy there is >= 13sp and
/// supporting copy >= 12sp.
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

/// Legacy spacing scale. New UI code uses [AppSpace].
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

/// Legacy radius scale. New UI code uses [AppRadius].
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
