import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shared motion language for 轻卡.
///
/// The values are intentionally identical to the timings used by the first
/// tokenised refresh: press 150ms, navigation/week selection 200ms, rings
/// 600ms. Centralising them here lets every surface respect the system
/// "remove animations" accessibility setting without changing the design.
abstract final class AppMotion {
  static const Duration press = Duration(milliseconds: 150);
  static const Duration nav = Duration(milliseconds: 200);
  static const Duration chip = Duration(milliseconds: 200);
  static const Duration page = Duration(milliseconds: 200);
  static const Duration theme = Duration(milliseconds: 200);
  static const Duration ring = Duration(milliseconds: 600);
  static const Duration staggerItem = Duration(milliseconds: 420);
  static const Duration staggerInterval = Duration(milliseconds: 50);
  static const Duration fast = Duration(milliseconds: 120);

  static const Curve easeOut = Curves.easeOut;
  static const Curve easeOutCubic = Curves.easeOutCubic;

  /// True when the platform asks apps to remove animations.
  static bool reduce(BuildContext context) =>
      MediaQuery.of(context).disableAnimations;

  /// Collapses [duration] to zero when reduced motion is requested.
  static Duration duration(BuildContext context, Duration duration) =>
      reduce(context) ? Duration.zero : duration;

  /// Elastic scroll physics used by full-page scroll views.
  ///
  /// The app intentionally uses the iOS-style rebound on Android too: the
  /// floating glass navigation and rounded cards read better with a spring
  /// than with the Android stretch effect.
  static ScrollPhysics scrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  static void selectionHaptic() => HapticFeedback.selectionClick();

  static void successHaptic() => HapticFeedback.lightImpact();
}

/// App-wide scroll behaviour.
///
/// Scrollables that do not specify their own physics get
/// [AppMotion.scrollPhysics] through [getScrollPhysics]. The Material
/// glow/stretch indicator is removed so the elastic rebound is the only
/// overscroll feedback. PageView carousels keep their page-snapping physics
/// and clamp at the ends.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      AppMotion.scrollPhysics(context);

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}
