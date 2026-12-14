import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import '../theme/glass.dart';

/// Vertical progressive blur used behind a transparent page header.
///
/// Place it above the scrolling content in a [Stack]. The blur is strongest at
/// the top (or at the bottom when [reverse] is true) and fades to nothing, so
/// content enters the header area without a hard edge. A scrim gradient on top
/// keeps status bar icons and the collapsed title readable.
///
/// The widget never handles pointer events; the page title and actions are
/// painted in a separate layer above it.
class ProgressiveBlurHeader extends StatelessWidget {
  const ProgressiveBlurHeader({
    super.key,
    required this.height,
    this.maxSigma = AppMetrics.headerBlurSigma,
    required this.scrimColor,
    this.scrimOpacity = AppMetrics.headerScrimOpacity,
    this.reverse = false,
  });

  /// Height of the blurred region, including the status bar when used at the
  /// top of the screen.
  final double height;

  /// Maximum backdrop blur at the strongest edge.
  final double maxSigma;

  /// Page background colour used by the readability scrim.
  final Color scrimColor;

  /// Opacity of the scrim at the strongest edge. It fades to zero at the other
  /// edge.
  final double scrimOpacity;

  /// When false the blur is strongest at the top; when true it is strongest at
  /// the bottom (used behind the floating navigation bar).
  final bool reverse;

  @override
  Widget build(BuildContext context) {
    final begin = reverse ? Alignment.bottomCenter : Alignment.topCenter;
    final end = reverse ? Alignment.topCenter : Alignment.bottomCenter;
    final mask = LinearGradient(
      begin: begin,
      end: end,
      colors: const [Colors.black, Colors.transparent],
    );
    final scrim = LinearGradient(
      begin: begin,
      end: end,
      colors: [
        scrimColor.withValues(alpha: scrimOpacity),
        scrimColor.withValues(alpha: 0),
      ],
    );

    return IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: ValueListenableBuilder<bool>(
          valueListenable: reduceGlassNotifier,
          builder: (context, blurDisabled, _) {
            final blur = !blurDisabled && maxSigma > 0;
            return Stack(
              fit: StackFit.expand,
              children: [
                // A single BackdropFilter with a vertical alpha mask is enough
                // for a smooth ramp; the scrim below hides any residual band.
                if (blur)
                  ClipRect(
                    key: const Key('progressive-blur-mask'),
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (rect) => mask.createShader(rect),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(
                          sigmaX: maxSigma,
                          sigmaY: maxSigma,
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                // Always present: this is the whole effect when the user turns
                // glass/blur off, and a readability scrim when blur is on.
                DecoratedBox(
                  key: const Key('progressive-blur-scrim'),
                  decoration: BoxDecoration(gradient: scrim),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
