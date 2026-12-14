import 'package:flutter/material.dart';

import 'accent_palette.dart';

/// Material used by the floating navigation. `glass` keeps the live backdrop
/// blur; `solid` is the low-cost fallback used when the user disables blur.
enum NavStyle { glass, solid }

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
    required this.track,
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
    required this.fasting,
    required this.warning,
    required this.warningStrong,
    required this.warningSoft,
    required this.excess,
    required this.glass,
    required this.glassBorder,
    required this.switchOff,
    required this.navUnselected,
    this.navStyle = NavStyle.glass,
    required this.text,
    required this.space,
    required this.radii,
    required this.shadows,
  });

  final Brightness brightness;

  final Color background;
  final Color card;
  final Color cardMuted;

  /// Fixed neutral track for rings, bars and progress rails.
  final Color track;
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
  final Color fasting;

  final Color warning;
  final Color warningStrong;
  final Color warningSoft;

  /// Over-target intake. A true red, kept distinct from the orange [warning].
  final Color excess;

  final Color glass;
  final Color glassBorder;
  final Color switchOff;
  final Color navUnselected;
  final NavStyle navStyle;

  final AppTextStyles text;
  final AppSpace space;
  final AppRadius radii;
  final AppShadows shadows;

  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color darkCard = Color(0xFF1C1C1E);

  /// Lifts a data color by [amount] in HSL lightness. Used to keep data
  /// colors legible on the dark card (~8% brighter).
  static Color brighten(Color color, double amount) {
    final hsl = HSLColor.fromColor(color);
    return hsl
        .withLightness((hsl.lightness + amount).clamp(0.0, 1.0))
        .toColor();
  }

  factory AppTokens.light(AccentPalette palette) {
    const card = lightCard;
    const warning = Color(0xFFE8845C);
    final warningStrong = AccentPalette.ensureContrast(warning, card, 4.5);
    final excess = AccentPalette.ensureContrast(
      const Color(0xFFD92D20),
      card,
      4.5,
    );
    const primary = Color(0xFF111214);
    // 5.45:1 on white and 4.83:1 on the page background. Supporting copy is
    // 13sp, so it must clear WCAG AA instead of looking decorative.
    const secondary = Color(0xFF646A73);
    const tertiary = Color(0xFFB5B9C0);
    return AppTokens(
      brightness: Brightness.light,
      background: const Color(0xFFF0F1F3),
      card: card,
      cardMuted: const Color(0xFFF2F3F5),
      track: const Color(0xFFEDEDEF),
      textPrimary: primary,
      textSecondary: secondary,
      // Decorative only. Body copy uses textPrimary so long text stays AA.
      textTertiary: tertiary,
      divider: const Color(0xFFE6E7E9),
      accent: palette.accent,
      accentStrong: palette.accentStrong,
      accentSoft: palette.accentSoft,
      onAccent: palette.onAccent,
      protein: const Color(0xFF5B8DEF),
      carbs: const Color(0xFFF2B84B),
      fat: const Color(0xFFA78BDA),
      sodium: const Color(0xFF9AA0A8),
      fasting: const Color(0xFFF08A3C),
      warning: warning,
      warningStrong: warningStrong,
      warningSoft: Color.alphaBlend(warning.withValues(alpha: 0.15), card),
      excess: excess,
      glass: Colors.white.withValues(alpha: 0.70),
      glassBorder: Colors.white.withValues(alpha: 0.60),
      switchOff: const Color(0xFFD9DBDF),
      navUnselected: secondary,
      text: AppTextStyles.light(
        primary: primary,
        secondary: secondary,
        tertiary: tertiary,
        accentStrong: palette.accentStrong,
      ),
      space: const AppSpace(),
      radii: const AppRadius(),
      shadows: AppShadows.light(palette.accentStrong),
    );
  }

  factory AppTokens.dark(AccentPalette palette) {
    const card = darkCard;
    const warning = Color(0xFFE8845C);
    final warningBright = brighten(warning, 0.08);
    final warningStrong = AccentPalette.ensureContrast(
      warningBright,
      card,
      4.5,
    );
    final excess = AccentPalette.ensureContrast(
      brighten(const Color(0xFFD92D20), 0.08),
      card,
      4.5,
    );
    const primary = Color(0xFFF5F5F7);
    const secondary = Color(0xFF949499);
    const tertiary = Color(0xFF5C5C61);
    return AppTokens(
      brightness: Brightness.dark,
      background: const Color(0xFF0B0B0C),
      card: card,
      cardMuted: const Color(0xFF2A2A2C),
      track: const Color(0xFF2C2C2E),
      textPrimary: primary,
      textSecondary: secondary,
      textTertiary: tertiary,
      divider: const Color(0xFF2C2C2E),
      // AccentPalette already lifts the seed by 8% for dark surfaces.
      accent: palette.accent,
      accentStrong: palette.accentStrong,
      accentSoft: palette.accentSoft,
      onAccent: palette.onAccent,
      protein: brighten(const Color(0xFF5B8DEF), 0.08),
      carbs: brighten(const Color(0xFFF2B84B), 0.08),
      fat: brighten(const Color(0xFFA78BDA), 0.08),
      sodium: brighten(const Color(0xFF9AA0A8), 0.08),
      fasting: brighten(const Color(0xFFF08A3C), 0.08),
      warning: warningBright,
      warningStrong: warningStrong,
      warningSoft: Color.alphaBlend(
        warningBright.withValues(alpha: 0.16),
        card,
      ),
      excess: excess,
      glass: const Color(0xFF2A2A2C).withValues(alpha: 0.70),
      glassBorder: Colors.white.withValues(alpha: 0.10),
      switchOff: const Color(0xFF3A3A3C),
      navUnselected: secondary,
      text: AppTextStyles.dark(
        primary: primary,
        secondary: secondary,
        tertiary: tertiary,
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

  /// Neutral rail behind rings, gauges and macro bars.
  Color trackOf(Color color) => track;

  /// Tinted rail used inside data-coloured pills and tags.
  Color tintOf(Color color, [double alpha = 0.15]) =>
      Color.alphaBlend(color.withValues(alpha: alpha), card);

  bool get isDark => brightness == Brightness.dark;

  /// One colour per feature, shared by the settings list and its detail page.
  /// Icons should use these values; switches use them as the active track.
  Color get featureAi => fat;
  Color get featureHealth => accent;
  Color get featureFasting => fasting;
  Color get featureBackup => carbs;
  Color get featureTargets => accentStrong;
  Color get featureDanger => warningStrong;

  @override
  AppTokens copyWith({
    Brightness? brightness,
    Color? background,
    Color? card,
    Color? cardMuted,
    Color? track,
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
    Color? fasting,
    Color? warning,
    Color? warningStrong,
    Color? warningSoft,
    Color? excess,
    Color? glass,
    Color? glassBorder,
    Color? switchOff,
    Color? navUnselected,
    NavStyle? navStyle,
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
      track: track ?? this.track,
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
      fasting: fasting ?? this.fasting,
      warning: warning ?? this.warning,
      warningStrong: warningStrong ?? this.warningStrong,
      warningSoft: warningSoft ?? this.warningSoft,
      excess: excess ?? this.excess,
      glass: glass ?? this.glass,
      glassBorder: glassBorder ?? this.glassBorder,
      switchOff: switchOff ?? this.switchOff,
      navUnselected: navUnselected ?? this.navUnselected,
      navStyle: navStyle ?? this.navStyle,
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
      track: Color.lerp(track, other.track, t)!,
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
      fasting: Color.lerp(fasting, other.fasting, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningStrong: Color.lerp(warningStrong, other.warningStrong, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      excess: Color.lerp(excess, other.excess, t)!,
      glass: Color.lerp(glass, other.glass, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      switchOff: Color.lerp(switchOff, other.switchOff, t)!,
      navUnselected: Color.lerp(navUnselected, other.navUnselected, t)!,
      navStyle: t < 0.5 ? navStyle : other.navStyle,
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
/// Body copy is 14sp, supporting copy is 13sp. Numbers use tabular figures so
/// counters do not jump while values animate. Group labels are deliberately
/// quiet: 13sp/w500 secondary, never larger than the card titles they head.
@immutable
class AppTextStyles {
  const AppTextStyles({
    required this.display,
    required this.pageTitle,
    required this.detailTitle,
    required this.section,
    required this.groupTitle,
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
    required this.unit,
    required this.button,
    required this.nav,
    required this.barTitle,
  });

  final TextStyle display;
  final TextStyle pageTitle;

  /// Left-aligned 28sp title used by pushed detail pages.
  final TextStyle detailTitle;
  final TextStyle section;

  /// 13sp/w500 secondary group label above a card.
  final TextStyle groupTitle;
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
  final TextStyle unit;
  final TextStyle button;
  final TextStyle nav;
  final TextStyle barTitle;

  static const _tabular = [FontFeature.tabularFigures()];
  static const _numericFamily = 'Manrope';

  factory AppTextStyles.light({
    required Color primary,
    required Color secondary,
    required Color tertiary,
    required Color accentStrong,
  }) {
    return AppTextStyles(
      display: TextStyle(
        fontSize: 44,
        height: 1.05,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.8,
        fontFamily: _numericFamily,
        fontFeatures: _tabular,
        color: primary,
      ),
      pageTitle: TextStyle(
        fontSize: 34,
        height: 1.12,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.7,
        color: primary,
      ),
      detailTitle: TextStyle(
        fontSize: 28,
        height: 1.16,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        color: primary,
      ),
      section: TextStyle(
        fontSize: 18,
        height: 1.25,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: primary,
      ),
      groupTitle: TextStyle(
        fontSize: 13,
        height: 1.3,
        fontWeight: FontWeight.w500,
        color: secondary,
      ),
      cardTitle: TextStyle(
        fontSize: 15,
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
        fontSize: 13,
        height: 1.4,
        fontWeight: FontWeight.w400,
        color: secondary,
      ),
      captionStrong: TextStyle(
        fontSize: 13,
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
        fontSize: 40,
        height: 1.05,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        fontFamily: _numericFamily,
        fontFeatures: _tabular,
        color: primary,
      ),
      numberLarge: TextStyle(
        fontSize: 36,
        height: 1.1,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        fontFamily: _numericFamily,
        fontFeatures: _tabular,
        color: primary,
      ),
      number: TextStyle(
        fontSize: 20,
        height: 1.2,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
        fontFamily: _numericFamily,
        fontFeatures: _tabular,
        color: primary,
      ),
      numberSmall: TextStyle(
        fontSize: 16,
        height: 1.3,
        fontWeight: FontWeight.w600,
        fontFamily: _numericFamily,
        fontFeatures: _tabular,
        color: primary,
      ),
      unit: TextStyle(
        fontSize: 15,
        height: 1.2,
        fontWeight: FontWeight.w500,
        color: secondary,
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
      barTitle: TextStyle(
        fontSize: 17,
        height: 1.2,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: primary,
      ),
    );
  }

  factory AppTextStyles.dark({
    required Color primary,
    required Color secondary,
    required Color tertiary,
    required Color accentStrong,
  }) => AppTextStyles.light(
    primary: primary,
    secondary: secondary,
    tertiary: tertiary,
    accentStrong: accentStrong,
  );

  static AppTextStyles lerp(AppTextStyles a, AppTextStyles b, double t) {
    return AppTextStyles(
      display: TextStyle.lerp(a.display, b.display, t)!,
      pageTitle: TextStyle.lerp(a.pageTitle, b.pageTitle, t)!,
      detailTitle: TextStyle.lerp(a.detailTitle, b.detailTitle, t)!,
      section: TextStyle.lerp(a.section, b.section, t)!,
      groupTitle: TextStyle.lerp(a.groupTitle, b.groupTitle, t)!,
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
      unit: TextStyle.lerp(a.unit, b.unit, t)!,
      button: TextStyle.lerp(a.button, b.button, t)!,
      nav: TextStyle.lerp(a.nav, b.nav, t)!,
      barTitle: TextStyle.lerp(a.barTitle, b.barTitle, t)!,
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
  double get card => AppSpacing.s20;
  double get gap => AppSpacing.s12;
  double get hairline => 0.5;
}

@immutable
class AppRadius {
  const AppRadius();

  double get card => AppRadii.r24;
  double get nested => AppRadii.r16;
  double get small => AppRadii.r14;
  double get button => AppRadii.r14;
  double get sheet => AppRadii.r28;
  double get pill => AppRadii.r999;
  double get dot => AppRadii.r4;
  double get nav => AppRadii.r32;
  double get iconTile => AppRadii.r10;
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
    return const AppShadows(
      card: [],
      soft: [],
      nav: [
        BoxShadow(
          color: Color(0x14000000),
          blurRadius: 20,
          offset: Offset(0, 6),
        ),
      ],
      camera: [],
    );
  }

  factory AppShadows.dark(Color accentStrong) {
    return const AppShadows(
      card: [],
      soft: [],
      nav: [
        BoxShadow(
          color: Color(0x14000000),
          blurRadius: 20,
          offset: Offset(0, 6),
        ),
      ],
      camera: [],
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
  /// Visual height of the floating capsule. The camera sits inside it.
  static const double bottomNavHeight = 64;
  static const double bottomNavBarHeight = 64;
  static const double bottomNavCameraSize = 48;
  static const double bottomNavProtrusion = 0;
  static const double bottomNavBottomGap = 8;
  static const double bottomNavMargin = 16;
  static const double bottomNavBlurSigma = 28;
  static const double pageBottomGap = 24;

  /// Distance from the status bar to the top of the large page title.
  static const double largeTitleTopInset = 56;

  /// Height of the collapsed left-aligned title shown once the large title
  /// scrolls under the header blur.
  static const double collapsedBarHeight = 44;

  /// Progressive header blur used by the four root tabs.
  ///
  /// The soft edge comes from the `soft_edge_blur` package: the scrolling
  /// content is captured and a fixed top-edge Gaussian blur is masked along a
  /// vertical gradient, strongest at the top edge and fading to sharp content
  /// at the bottom of the header. While expanded, the header height is derived
  /// from the measured title block so the text sits at the vertical midpoint
  /// of the blur, with the fade extending below the text; as the title
  /// collapses, the blur shrinks back to the collapsed bar plus
  /// [headerBlurFade]. [headerBlurSigma] is the Gaussian sigma at the top
  /// edge; [headerBlurFadeStart] keeps that top portion fully blurred before
  /// the edge fades over the remaining height. The scrim keeps status bar
  /// icons and the collapsed title legible over blurred content.
  static const double headerBlurSigma = 36;
  static const double headerBlurFadeStart = 0.2;
  static const double headerBlurFade = 16;

  /// Five-stop readability scrim. Colours come from the current page
  /// background; only the alpha values are listed here. The last stop is fully
  /// transparent so the scrim disappears exactly at the bottom of the header.
  static const List<double> headerScrimOpacities = <double>[
    0.72,
    0.46,
    0.2,
    0.05,
    0,
  ];

  /// Stronger scrim used when background blur is turned off, so the collapsed
  /// title stays legible over sharp content scrolling underneath.
  static const List<double> headerScrimFallbackOpacities = <double>[
    0.96,
    0.84,
    0.54,
    0.18,
    0,
  ];
  static const List<double> headerScrimStops = <double>[0, 0.3, 0.55, 0.8, 1];

  /// Width reserved for the trailing header actions when measuring the large
  /// title, so the title never runs underneath the "第 N 天" tag or icon button.
  static const double headerActionSlotWidth = 96;

  /// Compact top bar used by pushed detail pages: back target plus centred
  /// title. It is deliberately shorter than a root page's large title.
  static const double detailBarHeight = 52;
  static const double detailBackSize = 44;

  /// 28dp rounded-square data icon used in bento cards and settings rows.
  static const double iconTileSize = 28;
  static const double iconGlyphSize = 15;

  /// Home macro rings: 60dp diameter with a 12dp round stroke.
  static const double ringDiameter = 60;
  static const double ringStroke = 12;

  /// Settings rows and the inset of their hairline dividers.
  static const double settingRowHeight = 56;
  static const double dividerIndent = 56;

  /// Shared control metrics from the secondary-page pass.
  static const double inputRowHeight = 52;
  static const double primaryButtonHeight = 50;
  static const double secondaryButtonHeight = 44;
  static const double compactRowHeight = 56;

  /// Fixed height that keeps the two half-card rows on the home page aligned.
  static const double halfCardHeight = 168;
}

/// Public colors kept for legacy screens and platform glue.
///
/// New code should prefer `context.tokens`. These constants mirror the light
/// token set so untouched screens remain readable after the light-mode switch.
abstract final class AppColors {
  static const bg = Color(0xFFF0F1F3);
  static const bg2 = bg;
  static const bg3 = bg;
  static const surface = Color(0xFFFFFFFF);
  static const sheet = Color(0xFFFFFFFF);
  static const snack = Color(0xFF111214);
  static const snackLight = Color(0xFFFFFFFF);

  static const mint = Color(0xFF5B8DEF);
  static const mintDeep = Color(0xFF2F5FE0);
  static const onMint = Color(0xFFFFFFFF);

  static const orange = Color(0xFFE8845C);
  static const orangeStrong = Color(0xFFC94F40);
  static const onOrange = Color(0xFFFFFFFF);
  static const red = Color(0xFFC94F40);

  static const focus = Color(0xFF5B8DEF);
  static const blue = Color(0xFF5B8DEF);
  static const pink = Color(0xFFF08A3C);
  static const yellow = Color(0xFFF2B84B);
  static const purple = Color(0xFFA78BDA);
  static const sky = Color(0xFF5B8DEF);

  static const text = Color(0xFF111214);
  static const muted = Color(0xFF8A8F98);
  static const faint = Color(0xFFB5B9C0);
  static const stroke = Color(0xFFE6E7E9);
  static const fill = Color(0xFFF2F3F5);
  static const switchOff = Color(0xFFD9DBDF);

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
  static const s40 = 40.0;
  static const s44 = 44.0;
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
