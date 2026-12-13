import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/app_motion.dart';

void main() {
  testWidgets('app scroll behaviour bounces on every platform', (tester) async {
    late ScrollPhysics physics;
    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: const AppScrollBehavior(),
        home: Builder(
          builder: (context) {
            physics = ScrollConfiguration.of(context).getScrollPhysics(context);
            return const SizedBox();
          },
        ),
      ),
    );

    expect(physics, isA<BouncingScrollPhysics>());
    expect(physics.parent, isA<AlwaysScrollableScrollPhysics>());
  });

  testWidgets('app scroll behaviour drops the Material overscroll indicator', (
    tester,
  ) async {
    const child = SizedBox(key: Key('scroll-child'));
    late Widget indicator;
    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: const AppScrollBehavior(),
        home: Builder(
          builder: (context) {
            indicator = const AppScrollBehavior().buildOverscrollIndicator(
              context,
              child,
              const ScrollableDetails.vertical(),
            );
            return const SizedBox();
          },
        ),
      ),
    );

    expect(indicator, same(child));
  });
}
