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
/// Each layer uses a progressively larger sigma towards the strong edge. The
/// widest layer gets [minSigma], because its clipped bottom edge meets the
/// unblurred page and must not leave a visible line. The scrim fades to fully
/// transparent at the same bottom edge.
///
/// The widget never handles pointer events; the page title and actions are
/// painted in a separate layer above it.
class ProgressiveBlur extends StatelessWidget {
  const ProgressiveBlur({
    super.key,
    required this.height,
    this.layers = AppMetrics.headerBlurLayers,
    this.sigma = AppMetrics.headerBlurSigma,
    this.minSigma = AppMetrics.headerBlurMinSigma,
    required this.scrimColor,
    this.reverse = false,
  }) : assert(height >= 0),
       assert(layers > 0),
       assert(sigma >= 0),
       assert(minSigma >= 0 && minSigma <= sigma);

  /// Height of the blurred region, including the status bar when used at the
  /// top of the screen. The scrim covers exactly the same height.
  final double height;

  /// Number of stacked blur layers. The layer count controls how many discrete
  /// steps the ramp has; more layers make the transition smoother.
  final int layers;

  /// Blur sigma of the narrowest (strongest-edge) layer.
  final double sigma;

  /// Blur sigma of the widest layer. The widest layer's clipped bottom edge is
  /// the only one that meets unblurred content, so it gets the smallest sigma
  /// to keep that boundary invisible.
  final double minSigma;

  /// Page background colour used by the readability scrim. Pass the current
  /// theme background rather than a literal colour.
  final Color scrimColor;

  /// When false the blur is strongest at the top; when true it is strongest at
  /// the bottom (used behind the floating navigation bar).
  final bool reverse;

  double _sigmaForLayer(int index) {
    if (layers == 1) return sigma;
    final position = index / (layers - 1);
    return minSigma + (sigma - minSigma) * position;
  }

  @override
  Widget build(BuildContext context) {
    final begin = reverse ? Alignment.bottomCenter : Alignment.topCenter;
    final end = reverse ? Alignment.topCenter : Alignment.bottomCenter;
    final scrim = LinearGradient(
      begin: begin,
      end: end,
      colors: [
        for (final opacity in AppMetrics.headerScrimOpacities)
          scrimColor.withValues(alpha: opacity),
      ],
      stops: AppMetrics.headerScrimStops,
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
                            sigmaX: _sigmaForLayer(i),
                            sigmaY: _sigmaForLayer(i),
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
