import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
