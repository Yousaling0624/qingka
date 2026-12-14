import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/app_tokens.dart';
import 'package:qingka/core/theme/glass.dart';
import 'package:qingka/core/widgets/progressive_blur.dart';

const _scrimColor = Color(0xFFF0F1F3);

Widget _host({double height = 120}) {
  return MaterialApp(
    home: Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: ColoredBox(color: Color(0xFFFF9800))),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ProgressiveBlur(height: height, scrimColor: _scrimColor),
          ),
        ],
      ),
    ),
  );
}

int _activeBands() {
  var count = 0;
  for (var i = 0; i < AppMetrics.headerBlurLayers; i++) {
    final sigma = ProgressiveBlur.sigmaForBand(
      i,
      AppMetrics.headerBlurLayers,
      AppMetrics.headerBlurSigma,
    );
    if (sigma >= AppMetrics.headerBlurMinSigma) count++;
  }
  return count;
}

void main() {
  setUp(() => reduceGlassNotifier.value = false);
  tearDown(() => reduceGlassNotifier.value = false);

  testWidgets('tiles adjacent clipped blur bands over the content', (
    tester,
  ) async {
    const height = 160.0;
    await tester.pumpWidget(_host(height: height));

    final active = _activeBands();
    expect(active, greaterThan(8));
    expect(active, lessThanOrEqualTo(AppMetrics.headerBlurLayers));
    expect(find.byType(BackdropFilter), findsNWidgets(active));
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.byType(ClipPath), findsNothing);
    expect(
      find.descendant(
        of: find.byType(ProgressiveBlur),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );
    expect(find.byKey(const Key('progressive-blur-scrim')), findsOneWidget);
    expect(tester.getSize(find.byType(ProgressiveBlur)).height, height);

    // Bands tile the header from the top edge down; the last active band ends
    // where the remaining (near-zero sigma) bands begin.
    const bandHeight = height / AppMetrics.headerBlurLayers;
    for (var i = 0; i < active; i++) {
      final band = find.byKey(ValueKey('progressive-blur-layer-$i'));
      expect(band, findsOneWidget);
      expect(tester.getSize(band).height, closeTo(bandHeight, 0.01));
      expect(tester.getTopLeft(band).dy, closeTo(i * bandHeight, 0.01));
    }
    expect(
      find.byKey(ValueKey('progressive-blur-layer-$active')),
      findsNothing,
    );
  });

  testWidgets('sigma starts strong at the top and eases down', (tester) async {
    const height = 160.0;
    await tester.pumpWidget(_host(height: height));

    final sigmas = <double>[];
    for (var i = 0; i < _activeBands(); i++) {
      final filter = tester
          .widget<BackdropFilter>(
            find.descendant(
              of: find.byKey(ValueKey('progressive-blur-layer-$i')),
              matching: find.byType(BackdropFilter),
            ),
          )
          .filter!;
      final expected = ProgressiveBlur.sigmaForBand(
        i,
        AppMetrics.headerBlurLayers,
        AppMetrics.headerBlurSigma,
      );
      expect(filter, ImageFilter.blur(sigmaX: expected, sigmaY: expected));
      sigmas.add(expected);
    }

    expect(sigmas.first, AppMetrics.headerBlurSigma);
    expect(sigmas.first, greaterThanOrEqualTo(20));
    expect(sigmas.last, lessThan(2));
    for (var i = 1; i < sigmas.length; i++) {
      expect(sigmas[i], lessThan(sigmas[i - 1]));
    }
  });

  testWidgets('scrim uses the theme background and five eased stops', (
    tester,
  ) async {
    await tester.pumpWidget(_host());

    final box = tester.widget<DecoratedBox>(
      find.byKey(const Key('progressive-blur-scrim')),
    );
    final gradient =
        (box.decoration as BoxDecoration).gradient! as LinearGradient;
    expect(gradient.begin, Alignment.topCenter);
    expect(gradient.end, Alignment.bottomCenter);
    expect(gradient.stops, AppMetrics.headerScrimStops);
    expect(gradient.colors, [
      for (final opacity in AppMetrics.headerScrimOpacities)
        _scrimColor.withValues(alpha: opacity),
    ]);
    expect(gradient.colors.last.a, 0);
  });

  testWidgets('single-layer ramp uses the configured sigma', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(child: ColoredBox(color: Color(0xFFFF9800))),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ProgressiveBlur(
                  height: 40,
                  scrimColor: _scrimColor,
                  layers: 1,
                  sigma: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byType(BackdropFilter), findsOneWidget);
    final filter = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
    expect(filter.filter, ImageFilter.blur(sigmaX: 12, sigmaY: 12));
  });

  testWidgets('blur-off falls back to the scrim gradient only', (tester) async {
    await tester.pumpWidget(_host());

    reduceGlassNotifier.value = true;
    await tester.pump();

    expect(find.byType(BackdropFilter), findsNothing);
    expect(
      find.byKey(const ValueKey('progressive-blur-layer-0')),
      findsNothing,
    );
    final box = tester.widget<DecoratedBox>(
      find.byKey(const Key('progressive-blur-scrim')),
    );
    final gradient =
        (box.decoration as BoxDecoration).gradient! as LinearGradient;
    expect(gradient.colors, [
      for (final opacity in AppMetrics.headerScrimFallbackOpacities)
        _scrimColor.withValues(alpha: opacity),
    ]);
    expect(gradient.colors.first.a, greaterThan(0.9));
    expect(gradient.colors.last.a, 0);
  });

  testWidgets('never intercepts taps', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: ElevatedButton(
                      onPressed: () => taps++,
                      child: const Text('tap'),
                    ),
                  ),
                ),
              ),
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ProgressiveBlur(height: 120, scrimColor: _scrimColor),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('tap'));
    expect(taps, 1);
  });
}
