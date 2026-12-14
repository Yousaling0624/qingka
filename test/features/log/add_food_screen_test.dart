import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/bento.dart';
import 'package:qingka/features/log/add_food_screen.dart';

import '../../support/fixtures.dart';

DateTime _day = DateTime(2026, 1, 15);

Widget _app({required List<Food> foods, ThemeData? theme}) {
  return ProviderScope(
    overrides: [
      foodSearchResultsProvider.overrideWith((ref) => Stream.value(foods)),
    ],
    child: MaterialApp(
      theme: theme ?? AppTheme.light(),
      home: AddFoodScreen(mealType: 'breakfast', day: _day),
    ),
  );
}

void _useViewport(WidgetTester tester, Size size, {double textScale = 1}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

TextField _field(WidgetTester tester, String label) {
  return tester
      .widgetList<TextField>(find.byType(TextField))
      .firstWhere((field) => field.decoration?.labelText == label);
}

void main() {
  testWidgets('row shows default-unit calories and opens the unit sheet', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 2400));
    final bun = makeFood(
      name: '馒头',
      caloriesPer100g: 223,
      proteinPer100g: 7,
      fatPer100g: 1.1,
      carbsPer100g: 47,
      sodiumPer100g: 165,
      defaultPortionGrams: 50,
      portionLabel: '1个',
      unitsJson: '[{"label":"个","grams":50},{"label":"小个","grams":30}]',
    );

    await tester.pumpWidget(_app(foods: [bun]));
    await tester.pumpAndSettle();

    expect(find.text('馒头'), findsOneWidget);
    expect(find.textContaining('111.5 kcal/1个'), findsOneWidget);
    expect(find.textContaining('每100g 223 kcal'), findsOneWidget);
    expect(find.byTooltip('快速添加 1个'), findsOneWidget);

    await tester.tap(find.text('馒头'));
    await tester.pumpAndSettle();

    // Unit chips: grams plus the food's own units.
    expect(find.text('克'), findsOneWidget);
    expect(find.text('个'), findsWidgets);
    expect(find.text('小个'), findsOneWidget);
    expect(find.text('添加到早餐'), findsOneWidget);
    expect(find.text('111.5 kcal'), findsOneWidget);

    final amount = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '数量',
    );
    expect(amount, findsOneWidget);
    expect(_field(tester, '数量').controller!.text, '1');

    // 2 units × 50 g = 100 g, 223 kcal.
    await tester.enterText(amount, '2');
    await tester.pump();
    expect(find.text('223 kcal'), findsOneWidget);
    expect(find.text('≈ 100 g'), findsOneWidget);

    // Switching to grams preserves the same physical portion.
    await tester.tap(find.text('克'));
    await tester.pump();
    expect(_field(tester, '数量').controller!.text, '100');
    expect(find.text('223 kcal'), findsOneWidget);

    // Absurd pasted input is rejected before it can reach the preview.
    await tester.enterText(amount, '1000000000');
    await tester.pump();
    expect(_field(tester, '数量').controller!.text, '100');

    // Zero is blocked by validation rather than silently replaced.
    await tester.enterText(amount, '0');
    await tester.pump();
    expect(find.text('份量需大于 0'), findsOneWidget);
    final addButton = tester.widget<PillButton>(
      find.widgetWithText(PillButton, '添加到早餐'),
    );
    expect(addButton.onPressed, isNull);
  });

  testWidgets('portion sheet fits a small screen at 1.5x text scale', (
    tester,
  ) async {
    _useViewport(tester, const Size(360, 640), textScale: 1.5);
    final egg = makeFood(
      name: '鸡蛋',
      caloriesPer100g: 139,
      proteinPer100g: 13.1,
      fatPer100g: 8.6,
      carbsPer100g: 2.4,
      sodiumPer100g: 131.5,
      defaultPortionGrams: 50,
      portionLabel: '1个',
      unitsJson: '[{"label":"个","grams":50}]',
    );

    await tester.pumpWidget(_app(foods: [egg], theme: AppTheme.dark()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('鸡蛋'));
    await tester.pumpAndSettle();

    expect(find.text('添加到早餐'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
