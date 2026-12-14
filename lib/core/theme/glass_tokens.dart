import 'package:flutter/animation.dart';

/// Tunable optical and motion values for the floating liquid-glass navigation.
///
/// Keep every hand-tuned number here so the feel can be adjusted on a real
/// device without touching layout or routing code. Distances are logical
/// pixels; strengths are display-referred from `0` to `1`.
abstract final class GlassTokens {
  // ---------------------------------------------------------------------------
  // Outer capsule
  // ---------------------------------------------------------------------------

  /// Backdrop blur sigma. 12 keeps page content readable but soft.
  static const double capsuleFrostSigma = 12;

  /// White wash mixed over the refracted backdrop.
  static const double capsuleTintOpacity = 0.35;

  /// The capsule only supports the text above it, so refraction stays weak.
  static const double capsuleRefractionHeight = 10;
  static const double capsuleRefractionAmount = 10;
  static const double capsuleDispersion = 0;

  static const double capsuleHighlight = 0.8;
  static const double capsuleContourStrength = 0.35;
  static const double capsuleContourDirectionality = 0.8;
  static const double capsuleBevelShadowStrength = 0.04;
  static const double capsuleSaturation = 1.08;
  static const double capsuleTransmissionGamma = 0.98;

  // ---------------------------------------------------------------------------
  // Selection lens
  // ---------------------------------------------------------------------------

  /// Thickness of the refracting bevel. Larger values bend more of the label.
  static const double lensRefractionHeight = 10;

  /// How far inside the silhouette the rim samples the backdrop. Above
  /// [lensRefractionHeight] the rim folds content, which reads as real glass.
  static const double lensRefractionAmount = 16;

  /// RGB split along the refracted rim. Negative bends blue more than red,
  /// like real glass.
  static const double lensDispersion = -0.2;

  /// The lens face is clear; the selected label stays crisp in the centre.
  static const double lensFrostSigma = 0;

  static const double lensHighlight = 1;
  static const double lensContourStrength = 0.38;
  static const double lensContourDirectionality = 0.85;
  static const double lensBevelShadowStrength = 0.08;
  static const double lensSaturation = 1.12;
  static const double lensTransmissionGamma = 1;

  /// The renderer never enlarges the backdrop; the 1.1x centre magnification
  /// is applied to the selected icon and label instead.
  static const double lensBackdropShrink = 0;
  static const double lensTintOpacity = 0.05;

  /// How far the capsule reaches past its tab on each side (about 8dp).
  static const double lensHorizontalOutset = 8;

  /// Horizontal inset of the tab row from the capsule wall. The end tabs need
  /// this room so their lens is not clipped by the capsule.
  static const double capsuleContentInset = 9;

  /// Lens height and capsule radius. Kept in sync with
  /// [AppMetrics.bottomNavBarHeight]. The taller lens keeps the icon and
  /// label in the flat centre while only the rim refracts.
  static const double lensHeight = 60;
  static const double lensRadius = lensHeight / 2;

  /// Scale applied to the selected icon and label at rest.
  static const double lensContentScale = 1.10;

  // ---------------------------------------------------------------------------
  // Liquid deformation
  // ---------------------------------------------------------------------------

  /// Peak horizontal stretch while the lens travels.
  static const double stretchRatio = 0.08;

  /// Peak vertical compression while the lens travels (volume preservation).
  static const double squashRatio = 0.04;

  /// Indicator speed (px/s) that maps to the full stretch.
  static const double stretchSpeed = 1100;

  /// Rough drag speed (px/s) that maps to the full stretch while following
  /// the finger.
  static const double dragStretchSpeed = 900;

  // ---------------------------------------------------------------------------
  // Motion
  // ---------------------------------------------------------------------------

  static const double springMass = 1;
  static const double springStiffness = 280;

  /// Slightly under 1, so the lens passes its tab once and settles back.
  static const double springDampingRatio = 0.62;

  // ---------------------------------------------------------------------------
  // Painted rims
  // ---------------------------------------------------------------------------

  static const double borderWidth = 1;
  static const double capsuleBorderTopOpacity = 0.9;
  static const double capsuleBorderBottomOpacity = 0.2;
  static const double lensTopHighlightOpacity = 0.95;
  static const double lensBottomHighlightOpacity = 0.55;
  static const double lensSideShadowOpacity = 0.18;

  /// Neutral rim paint. White for the highlight, black for the side walls.
  static const Color highlightWhite = Color(0xFFFFFFFF);
  static const Color shadeBlack = Color(0xFF000000);

  /// Light-mode label colour from the reference. Dark mode keeps the theme's
  /// brighter secondary so labels stay legible.
  static const Color navUnselectedLight = Color(0xFF6B7280);
}
