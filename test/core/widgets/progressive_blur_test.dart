import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/app_tokens.dart';
import 'package:qingka/core/theme/glass.dart';
import 'package:qingka/core/widgets/progressive_blur.dart';

const _scrimColor = Color(0xFFF0F1F3);

Widget _host({bool reverse = false, double height = 120}) {
  return MaterialApp(
    home: Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: ColoredBox(color: Color(0xFFFF9800))),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ProgressiveBlur(
              height: height,
              scrimColor: _scrimColor,
              reverse: reverse,
            ),
          ),
        ],
      ),
    ),
  );
}

void main() {
  setUp(() => reduceGlassNotifier.value = false);
  tearDown(() => reduceGlassNotifier.value = false);

  testWidgets('stacks sixteen clipped backdrop blurs above the content', (
    tester,
  ) async {
    await tester.pumpWidget(_host());

    expect(
      find.byType(BackdropFilter),
      findsNWidgets(AppMetrics.headerBlurLayers),
    );
    expect(AppMetrics.headerBlurLayers, 16);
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
    expect(tester.getSize(find.byType(ProgressiveBlur)).height, 120);

    // The topmost layer covers the whole header; each following layer stops
    // one step earlier so the blur accumulates towards the top edge.
    for (var i = 0; i < AppMetrics.headerBlurLayers; i++) {
      final layer = find.byKey(ValueKey('progressive-blur-layer-$i'));
      expect(layer, findsOneWidget);
      expect(tester.getSize(layer).height, closeTo(120 * (1 - i / 16), 0.01));
    }
  });

  testWidgets('widest layer has the smallest sigma, growing inwards', (
    tester,
  ) async {
    await tester.pumpWidget(_host());

    ImageFilter filterAt(int index) => tester
        .widget<BackdropFilter>(
          find.descendant(
            of: find.byKey(ValueKey('progressive-blur-layer-$index')),
            matching: find.byType(BackdropFilter),
          ),
        )
        .filter!;

    expect(
      filterAt(0),
      ImageFilter.blur(
        sigmaX: AppMetrics.headerBlurMinSigma,
        sigmaY: AppMetrics.headerBlurMinSigma,
      ),
    );
    expect(
      filterAt(AppMetrics.headerBlurLayers - 1),
      ImageFilter.blur(
        sigmaX: AppMetrics.headerBlurSigma,
        sigmaY: AppMetrics.headerBlurSigma,
      ),
    );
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
      _scrimColor.withValues(alpha: 0.8),
      _scrimColor.withValues(alpha: 0.5),
      _scrimColor.withValues(alpha: 0.2),
      _scrimColor.withValues(alpha: 0.05),
      _scrimColor.withValues(alpha: 0),
    ]);
    expect(gradient.colors.last.a, 0);
  });

  testWidgets('reverse flips the ramp and anchors layers at the bottom', (
    tester,
  ) async {
    await tester.pumpWidget(_host(reverse: true));

    final box = tester.widget<DecoratedBox>(
      find.byKey(const Key('progressive-blur-scrim')),
    );
    final gradient =
        (box.decoration as BoxDecoration).gradient! as LinearGradient;
    expect(gradient.begin, Alignment.bottomCenter);
    expect(gradient.end, Alignment.topCenter);
    expect(gradient.colors.first, _scrimColor.withValues(alpha: 0.8));
    expect(gradient.colors.last.a, 0);

    final layer = tester.widget<Positioned>(
      find
          .ancestor(
            of: find.byKey(
              const ValueKey(
                'progressive-blur-layer-${AppMetrics.headerBlurLayers - 1}',
              ),
            ),
            matching: find.byType(Positioned),
          )
          .first,
    );
    expect(layer.top, isNull);
    expect(layer.bottom, 0);
    expect(tester.getSize(find.byType(ProgressiveBlur)).height, 120);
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
    expect(find.byKey(const Key('progressive-blur-scrim')), findsOneWidget);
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
