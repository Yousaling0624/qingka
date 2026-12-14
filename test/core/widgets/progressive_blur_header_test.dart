import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/glass.dart';
import 'package:qingka/core/widgets/progressive_blur_header.dart';

Widget _host({
  bool reverse = false,
  double height = 120,
  double scrimOpacity = 0.8,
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
            child: ProgressiveBlurHeader(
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

  testWidgets('renders a masked backdrop blur and a scrim', (tester) async {
    await tester.pumpWidget(_host());

    expect(find.byKey(const Key('progressive-blur-mask')), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.byKey(const Key('progressive-blur-scrim')), findsOneWidget);
    expect(tester.getSize(find.byType(ProgressiveBlurHeader)).height, 120);
  });

  testWidgets('reverse flips both gradients', (tester) async {
    await tester.pumpWidget(_host(reverse: true));

    final box = tester.widget<DecoratedBox>(
      find.byKey(const Key('progressive-blur-scrim')),
    );
    final gradient =
        (box.decoration as BoxDecoration).gradient! as LinearGradient;
    expect(gradient.begin, Alignment.bottomCenter);
    expect(gradient.end, Alignment.topCenter);
    expect(gradient.colors.first.a, closeTo(0.8, 0.01));
    expect(gradient.colors.last.a, 0);
  });

  testWidgets('blur-off falls back to the scrim gradient only', (tester) async {
    await tester.pumpWidget(_host());

    reduceGlassNotifier.value = true;
    await tester.pump();

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byKey(const Key('progressive-blur-mask')), findsNothing);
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
                child: ProgressiveBlurHeader(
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
