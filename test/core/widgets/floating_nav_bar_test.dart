import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/theme/glass.dart';
import 'package:qingka/core/theme/glass_tokens.dart';
import 'package:qingka/core/widgets/floating_nav_bar.dart';

Widget _host({required int index, ValueChanged<int>? onSelect}) {
  return MaterialApp(
    theme: AppTheme.light(),
    home: Scaffold(
      bottomNavigationBar: FloatingNavBar(
        index: index,
        onSelect: onSelect ?? (_) {},
        onCameraTap: () {},
        onCameraLongPress: () {},
      ),
    ),
  );
}

void main() {
  test('glass surfaces keep colour channels aligned along the rim', () {
    expect(GlassTokens.capsuleDispersion, 0);
    expect(GlassTokens.lensDispersion, 0);
  });

  testWidgets('floating nav shows four destinations and a camera', (
    tester,
  ) async {
    await tester.pumpWidget(_host(index: 0));

    for (final label in ['首页', '记录', '趋势', '我的']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byIcon(Icons.photo_camera_rounded), findsOneWidget);
    expect(find.byIcon(Icons.home_rounded), findsOneWidget);
    expect(find.byIcon(Icons.receipt_long_outlined), findsOneWidget);
    expect(tester.getSize(find.byType(FloatingNavBar)).height, 72);
  });

  testWidgets('selected destination uses its filled icon', (tester) async {
    await tester.pumpWidget(_host(index: 1));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.receipt_long_rounded), findsOneWidget);
    expect(find.byIcon(Icons.receipt_long_outlined), findsNothing);
    expect(find.byIcon(Icons.home_outlined), findsOneWidget);
  });

  testWidgets('tapping a destination reports its index', (tester) async {
    int? selected;
    await tester.pumpWidget(
      _host(index: 0, onSelect: (value) => selected = value),
    );

    await tester.tap(find.text('趋势'));
    await tester.pumpAndSettle();

    expect(selected, 2);
  });

  testWidgets('nav fits a narrow 360dp screen at 1.5x text', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(_host(index: 0));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    for (final label in ['首页', '记录', '趋势', '我的']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byIcon(Icons.photo_camera_rounded), findsOneWidget);
  });

  testWidgets('camera semantics advertise the quick-log sheet', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_host(index: 0));

    expect(find.bySemanticsLabel('快捷记录，长按直接拍照'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('camera supports tap and long press', (tester) async {
    var taps = 0;
    var longPresses = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          bottomNavigationBar: FloatingNavBar(
            index: 0,
            onSelect: (_) {},
            onCameraTap: () => taps++,
            onCameraLongPress: () => longPresses++,
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.photo_camera_rounded));
    await tester.longPress(find.byIcon(Icons.photo_camera_rounded));

    expect(taps, 1);
    expect(longPresses, 1);
  });

  testWidgets('dragging the lens snaps to the nearest destination', (
    tester,
  ) async {
    int? selected;
    await tester.pumpWidget(
      _host(index: 0, onSelect: (value) => selected = value),
    );
    await tester.pumpAndSettle();

    final start = tester.getCenter(find.byKey(FloatingNavBar.lensKey));
    // 800 wide test surface minus the bar's 16dp side margins and its 9dp
    // content insets leaves 750 for the row; a destination slot is
    // (750 - 64) / 4 = 171.5. The third destination is therefore two slots
    // and the camera slot to the right.
    await tester.dragFrom(start, const Offset(407, 0));
    await tester.pumpAndSettle();

    expect(selected, 2);
    expect(
      tester.getCenter(find.byKey(FloatingNavBar.lensKey)).dx,
      closeTo(518, 2),
    );
  });

  testWidgets('solid fallback keeps every destination tappable', (
    tester,
  ) async {
    reduceGlassNotifier.value = true;
    addTearDown(() => reduceGlassNotifier.value = false);
    int? selected;
    await tester.pumpWidget(
      _host(index: 0, onSelect: (value) => selected = value),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('趋势'));
    await tester.pumpAndSettle();

    expect(selected, 2);
    expect(find.byKey(FloatingNavBar.lensKey), findsOneWidget);
  });

  group('selection indicator states', () {
    setUp(() => FloatingNavBar.debugForceGlass = true);
    tearDown(() => FloatingNavBar.debugForceGlass = false);

    testWidgets('at rest it is opaque and inset from the capsule wall', (
      tester,
    ) async {
      await tester.pumpWidget(_host(index: 0));
      await tester.pumpAndSettle();

      final capsule = tester.getRect(find.byKey(FloatingNavBar.capsuleKey));
      final lens = tester.getRect(find.byKey(FloatingNavBar.lensKey));

      expect(lens.height, closeTo(GlassTokens.lensRestHeight, 0.01));
      expect(lens.top - capsule.top, closeTo(GlassTokens.lensRestInset, 0.01));
      expect(
        capsule.bottom - lens.bottom,
        closeTo(GlassTokens.lensRestInset, 0.01),
      );
      expect(
        lens.left - capsule.left,
        closeTo(GlassTokens.lensRestInset, 0.01),
      );

      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byKey(FloatingNavBar.lensKey),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final decoration = box.decoration as BoxDecoration;
      expect(decoration.color!.a, 1.0);
      // Full stadium: corner radius equals half the resting height.
      expect(
        decoration.borderRadius,
        BorderRadius.circular(GlassTokens.lensRestHeight / 2),
      );

      // Only the capsule plate keeps a glass layer while idle.
      expect(find.byType(LiquidGlass), findsOneWidget);
    });

    testWidgets('while travelling it becomes glass and then settles back', (
      tester,
    ) async {
      await tester.pumpWidget(_host(index: 0));
      await tester.pumpAndSettle();

      await tester.pumpWidget(_host(index: 2));
      await tester.pump(const Duration(milliseconds: 40));

      expect(find.byType(LiquidGlass), findsNWidgets(2));
      final moving = tester.getRect(find.byKey(FloatingNavBar.lensKey));
      expect(moving.height, greaterThan(GlassTokens.lensRestHeight));
      final fade = tester.widget<Opacity>(
        find.descendant(
          of: find.byKey(FloatingNavBar.lensKey),
          matching: find.byType(Opacity),
        ),
      );
      expect(fade.opacity, lessThan(1));

      // A tap hands over quickly: travel (240ms) plus the fade back (100ms)
      // finishes well under half a second, with no long spring tail.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(LiquidGlass), findsOneWidget);
      final settled = tester.getRect(find.byKey(FloatingNavBar.lensKey));
      expect(settled.height, closeTo(GlassTokens.lensRestHeight, 0.01));
      expect(settled.center.dx, greaterThan(moving.center.dx + 100));
    });

    testWidgets('dragging keeps the lens in its glass state', (tester) async {
      await tester.pumpWidget(_host(index: 0));
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(FloatingNavBar.lensKey)),
      );
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(LiquidGlass), findsNWidgets(2));
      expect(
        tester.getRect(find.byKey(FloatingNavBar.lensKey)).height,
        closeTo(GlassTokens.lensActiveHeight, 0.01),
      );

      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byType(LiquidGlass), findsOneWidget);
      expect(
        tester.getRect(find.byKey(FloatingNavBar.lensKey)).height,
        closeTo(GlassTokens.lensRestHeight, 0.01),
      );
    });
  });
}
