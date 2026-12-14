import 'package:flutter/animation.dart';

import 'app_tokens.dart';

/// Tunable optical and motion values for the floating liquid-glass navigation.
///
/// Keep every hand-tuned number here so the feel can be adjusted on a real
/// device without touching layout or routing code. Distances are logical
/// pixels; strengths are display-referred from `0` to `1`.
abstract final class GlassTokens {
  // ---------------------------------------------------------------------------
  // Outer capsule
  // ---------------------------------------------------------------------------

  /// Backdrop blur sigma. Light mode stays very clear so shapes and colours
  /// behind the capsule read through it; dark mode uses a slightly stronger
  /// blur because its smoked tint already dims the backdrop.
  static const double capsuleFrostSigmaLight = 2;
  static const double capsuleFrostSigmaDark = 5;

  /// Tint mixed over the refracted backdrop. Light mode uses a very thin
  /// white wash so the capsule looks like clear glass rather than frosted
  /// paper; dark mode mixes the dark card colour so the capsule reads as
  /// smoked glass instead of turning pale over the dark page.
  static const double capsuleTintOpacityLight = 0.10;
  static const double capsuleTintOpacityDark = 0.36;

  /// Refracting bevel and edge displacement. These match iOS regular glass
  /// (20 / 60); `refractionFitsShape` clamps them to 16 / 32 for the 64dp
  /// capsule, which is as thick a rim as the selection lens.
  static const double capsuleRefractionHeight = 20;
  static const double capsuleRefractionAmount = 60;

  /// Kept at 0: splitting the RGB channels in the refracting rim paints
  /// coloured fringes along the capsule's top and bottom edges.
  static const double capsuleDispersion = 0;

  /// Glint strength along the light axis. Dark mode keeps the softer default
  /// so the rim does not read as a bright white outline.
  static const double capsuleHighlightLight = 0.8;
  static const double capsuleHighlightDark = 0.6;
  static const double capsuleContourStrength = 0.35;
  static const double capsuleContourDirectionality = 0.8;
  static const double capsuleBevelShadowStrength = 0.06;
  static const double capsuleSaturation = 1.12;
  static const double capsuleTransmissionGamma = 1;

  // ---------------------------------------------------------------------------
  // Selection lens
  // ---------------------------------------------------------------------------

  /// Thickness of the refracting bevel. Larger values bend more of the label.
  static const double lensRefractionHeight = 10;

  /// How far inside the silhouette the rim samples the backdrop. Above
  /// [lensRefractionHeight] the rim folds content, which reads as real glass.
  static const double lensRefractionAmount = 16;

  /// Kept at 0: RGB split along the refracted rim showed up as coloured
  /// fringes on the lens's top and bottom edges.
  static const double lensDispersion = 0;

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

  /// How far the moving glass lens reaches past its tab on each side.
  static const double lensHorizontalOutset = 12;

  /// Horizontal inset of the tab row from the capsule wall. The end tabs need
  /// this room so their lens is not clipped by the capsule.
  static const double capsuleContentInset = 9;

  /// Resting selection: an opaque stadium tucked inside the capsule, inset
  /// from the capsule wall by [lensRestInset] on every side so the plate
  /// keeps a visible rim around it. Its corners are a full half-height
  /// radius, matching the reference.
  static const double lensRestInset = 4;
  static const double lensRestHeight =
      AppMetrics.bottomNavBarHeight - lensRestInset * 2;

  /// Rest horizontal outset from the tab slot. Together with
  /// [lensRestInset] inside [capsuleContentInset] this puts the block 4dp
  /// from the capsule wall, matching the vertical gap.
  static const double lensRestHorizontalOutset =
      capsuleContentInset - lensRestInset;
  static const double lensRestRadius = lensRestHeight / 2;

  /// Moving lens: the glass bulb swells past the capsule edge so its
  /// refraction and rim read as a floating bubble while it travels.
  static const double lensActiveHeight = AppMetrics.bottomNavBarHeight + 12;

  /// Morph timing between the resting block and the moving glass lens. Both
  /// are short so a tap hands over to the new tab almost immediately.
  static const Duration lensMorphIn = Duration(milliseconds: 90);
  static const Duration lensMorphOut = Duration(milliseconds: 100);

  /// Fixed travel time for a tap-driven selection change. The reference
  /// settles in roughly 200–330ms instead of a long spring oscillation.
  static const Duration lensTravelDuration = Duration(milliseconds: 240);
  static const Curve lensTravelCurve = Curves.easeOutCubic;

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
  static const double springStiffness = 420;

  /// Slightly under 1, so a dragged lens settles into its tab quickly with
  /// only a hint of overshoot.
  static const double springDampingRatio = 0.8;

  // ---------------------------------------------------------------------------
  // Painted rims
  // ---------------------------------------------------------------------------

  static const double borderWidth = 1;

  /// Outer capsule rim. Light mode keeps a crisp white highlight; dark mode
  /// drops to a faint hairline so the capsule is not outlined in white.
  static const double capsuleBorderTopOpacityLight = 0.8;
  static const double capsuleBorderBottomOpacityLight = 0.16;
  static const double capsuleBorderTopOpacityDark = 0.16;
  static const double capsuleBorderBottomOpacityDark = 0.03;

  static const double lensTopHighlightOpacityLight = 0.95;
  static const double lensBottomHighlightOpacityLight = 0.55;
  static const double lensTopHighlightOpacityDark = 0.78;
  static const double lensBottomHighlightOpacityDark = 0.4;
  static const double lensSideShadowOpacity = 0.18;

  /// Neutral rim paint. White for the highlight, black for the side walls.
  static const Color highlightWhite = Color(0xFFFFFFFF);
  static const Color shadeBlack = Color(0xFF000000);

  /// Light-mode label colour from the reference. Dark mode keeps the theme's
  /// brighter secondary so labels stay legible.
  static const Color navUnselectedLight = Color(0xFF6B7280);
}
