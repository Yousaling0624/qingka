import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/app_tokens.dart';
import 'package:qingka/core/theme/glass.dart';
import 'package:qingka/core/widgets/progressive_blur.dart';

Widget _host({
  bool reverse = false,
  double height = 120,
  double scrimOpacity = AppMetrics.headerScrimOpacity,
}) {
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
              scrimColor: const Color(0xFFF0F1F3),
              scrimOpacity: scrimOpacity,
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

  testWidgets('stacks clipped backdrop blurs above the content', (
    tester,
  ) async {
    await tester.pumpWidget(_host());

    expect(
      find.byType(BackdropFilter),
      findsNWidgets(AppMetrics.headerBlurLayers),
    );
    expect(find.byType(ShaderMask), findsNothing);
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
      expect(tester.getSize(layer).height, closeTo(120 * (1 - i / 8), 0.01));
    }
  });

  testWidgets('scrim fades from the top and layers are top anchored', (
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
    expect(gradient.colors.first.a, closeTo(0.75, 0.01));
    expect(gradient.colors.last.a, 0);

    final layer = tester.widget<Positioned>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('progressive-blur-layer-7')),
            matching: find.byType(Positioned),
          )
          .first,
    );
    expect(layer.top, 0);
    expect(layer.bottom, isNull);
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
    expect(gradient.colors.first.a, closeTo(0.75, 0.01));
    expect(gradient.colors.last.a, 0);

    final layer = tester.widget<Positioned>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('progressive-blur-layer-7')),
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
                child: ProgressiveBlur(
                  height: 120,
                  scrimColor: Color(0xFFF0F1F3),
                ),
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
