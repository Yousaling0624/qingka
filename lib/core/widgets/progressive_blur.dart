import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import '../theme/glass.dart';

/// Vertical progressive blur used behind a transparent page header or the
/// floating navigation.
///
/// Place it above the scrolling content in a [Stack]. The blur is strongest at
/// the top (or at the bottom when [reverse] is true) and fades to nothing, so
/// content enters the header area without a hard edge. A scrim gradient on top
/// keeps status bar icons and the collapsed title readable.
///
/// The filter is deliberately built from stacked, individually clipped
/// [BackdropFilter]s instead of one filter behind a [ShaderMask]. A mask would
/// paint its child into a new layer, leaving the backdrop filter nothing to
/// sample; the stacked layers keep every blur attached to the real backdrop and
/// accumulate more blur towards the strong edge.
///
/// The widget never handles pointer events; the page title and actions are
/// painted in a separate layer above it.
class ProgressiveBlur extends StatelessWidget {
  const ProgressiveBlur({
    super.key,
    required this.height,
    this.layers = AppMetrics.headerBlurLayers,
    this.sigma = AppMetrics.headerBlurSigma,
    required this.scrimColor,
    this.scrimOpacity = AppMetrics.headerScrimOpacity,
    this.reverse = false,
  }) : assert(height >= 0),
       assert(layers > 0),
       assert(sigma >= 0),
       assert(scrimOpacity >= 0 && scrimOpacity <= 1);

  /// Height of the blurred region, including the status bar when used at the
  /// top of the screen.
  final double height;

  /// Number of stacked blur layers. The layer count controls how many discrete
  /// steps the ramp has; more layers make the transition smoother.
  final int layers;

  /// Blur sigma of each individual layer. Because layers accumulate, the
  /// effective blur at the strongest edge is roughly `sigma * layers`.
  final double sigma;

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
            final blur = !blurDisabled && sigma > 0;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (blur)
                  // Large layers first, shrinking towards the strong edge.
                  // Every BackdropFilter samples the already-painted content
                  // below it, so the strongest edge accumulates all [layers].
                  for (var i = 0; i < layers; i++)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: reverse ? null : 0,
                      bottom: reverse ? 0 : null,
                      height: height * (1 - i / layers),
                      child: ClipRect(
                        key: ValueKey('progressive-blur-layer-$i'),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(
                            sigmaX: sigma,
                            sigmaY: sigma,
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                // Always present: this is the whole effect when the user turns
                // glass/blur off, and a readability scrim when blur is on.
                Positioned.fill(
                  child: DecoratedBox(
                    key: const Key('progressive-blur-scrim'),
                    decoration: BoxDecoration(gradient: scrim),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
