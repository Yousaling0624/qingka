import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/services/barcode_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/log/barcode_scan_screen.dart';

void main() {
  testWidgets('result card previews macros and updates with grams', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const product = BarcodeProduct(
      barcode: '6901234567890',
      name: '燕麦奶',
      brand: 'Oatly',
      caloriesPer100g: 46,
      proteinPer100g: 1,
      fatPer100g: 1.5,
      carbsPer100g: 6.7,
      sodiumPer100g: 40,
      quantityGrams: 250,
      category: '饮品',
    );
    final controller = TextEditingController(text: '100');
    addTearDown(controller.dispose);
    var added = false;
    var rescanned = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: BarcodeResultCard(
              product: product,
              gramsController: controller,
              fromLibrary: false,
              adding: false,
              mealType: 'breakfast',
              onAdd: () => added = true,
              onRescan: () => rescanned = true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('燕麦奶'), findsOneWidget);
    expect(find.text('Oatly'), findsOneWidget);
    expect(find.text('Open Food Facts'), findsOneWidget);
    expect(find.text('46 kcal'), findsOneWidget);
    expect(find.text('6.7 g'), findsOneWidget); // carbs at 100g
    expect(find.text('添加到早餐'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '250');
    await tester.pump();
    expect(find.text('115 kcal'), findsOneWidget);

    await tester.tap(find.text('添加到早餐'));
    expect(added, isTrue);

    await tester.tap(find.text('重新扫描'));
    expect(rescanned, isTrue);
  });

  testWidgets('result card fits a 360x640 screen at 1.5x text scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    const product = BarcodeProduct(
      barcode: '6901234567890',
      name: '全麦燕麦牛奶饮品（低糖版）',
      brand: '某个比较长的品牌名称',
      caloriesPer100g: 1234,
      proteinPer100g: 12.5,
      fatPer100g: 15.5,
      carbsPer100g: 67.5,
      sodiumPer100g: 400,
      quantityGrams: 250,
    );
    final controller = TextEditingController(text: '250');
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: BarcodeResultCard(
              product: product,
              gramsController: controller,
              fromLibrary: true,
              adding: false,
              mealType: 'lunch',
              onAdd: () {},
              onRescan: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('本地库'), findsOneWidget);
  });
}
