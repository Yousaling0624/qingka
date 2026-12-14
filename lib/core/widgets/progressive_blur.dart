import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import '../theme/glass.dart';

/// Vertical progressive blur used behind the root-tab header.
///
/// Place it above the scrolling content in a [Stack]. The blur is strongest at
/// the top and eases down to nothing at the bottom, so content scrolls behind
/// the header without a hard edge. A scrim gradient on top keeps status bar
/// icons and the collapsed title readable.
///
/// The ramp is built from a column of adjacent, individually clipped
/// [BackdropFilter] bands. Each band holds one blur sigma taken from an eased
/// curve, so the blur radius changes smoothly from top to bottom while every
/// band filters the original page content once. Unlike stacked accumulating
/// filters, a single band already carries the full [sigma], so even the top of
/// the header gets a strong frosted look without dozens of overlapping passes.
///
/// The widget never handles pointer events; the page title and actions are
/// painted in a separate layer above it.
class ProgressiveBlur extends StatelessWidget {
  const ProgressiveBlur({
    super.key,
    required this.height,
    required this.scrimColor,
    this.layers = AppMetrics.headerBlurLayers,
    this.sigma = AppMetrics.headerBlurSigma,
  }) : assert(height >= 0),
       assert(layers > 0),
       assert(sigma >= 0);

  /// Height of the blurred region, including the status bar when used at the
  /// top of the screen. The scrim covers exactly the same height.
  final double height;

  /// Page background colour used by the readability scrim. Pass the current
  /// theme background rather than a literal colour.
  final Color scrimColor;

  /// Number of blur bands between the strong top edge and the clear page.
  /// More bands make the sigma steps finer.
  final int layers;

  /// Blur sigma at the top edge of the header.
  final double sigma;

  /// Sigma for band [index] (0 is the top band).
  ///
  /// The falloff is slightly super-linear so the upper half stays strongly
  /// frosted and the lower half dissolves into sharp content.
  static double sigmaForBand(int index, int layers, double sigma) {
    if (layers == 1) return sigma;
    final t = index / layers;
    final eased = math.pow(1 - t, AppMetrics.headerBlurFalloff).toDouble();
    return sigma * eased;
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: ValueListenableBuilder<bool>(
          valueListenable: reduceGlassNotifier,
          builder: (context, blurDisabled, _) {
            final blur = !blurDisabled && sigma > 0;
            // Without blur the scrim carries all the legibility work, so it
            // becomes nearly opaque at the top and fades out towards the page.
            final scrim = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                for (final opacity
                    in blur
                        ? AppMetrics.headerScrimOpacities
                        : AppMetrics.headerScrimFallbackOpacities)
                  scrimColor.withValues(alpha: opacity),
              ],
              stops: AppMetrics.headerScrimStops,
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                if (blur)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < layers; i++)
                        Expanded(child: _blurBand(i)),
                    ],
                  ),
                // Always present: this is the readability scrim when blur is
                // on, and the whole effect when the user turns blur off.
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

  Widget _blurBand(int index) {
    final bandSigma = sigmaForBand(index, layers, sigma);
    if (bandSigma < AppMetrics.headerBlurMinSigma) {
      return const SizedBox.expand();
    }
    return ClipRect(
      key: ValueKey('progressive-blur-layer-$index'),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: bandSigma, sigmaY: bandSigma),
        child: const SizedBox.expand(),
      ),
    );
  }
}
