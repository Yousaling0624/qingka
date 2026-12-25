import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/food_units.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/barcode_food_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/log/barcode_scan_screen.dart';
import 'package:qingka/features/log/custom_food_screen.dart';

class _FakeBarcodeFoodService extends BarcodeFoodService {
  _FakeBarcodeFoodService(super.db, this.onLookup);

  final Future<BarcodeLookupResult> Function(String code) onLookup;

  @override
  Future<BarcodeLookupResult> lookup(String rawCode) => onLookup(rawCode);
}

void _useViewport(WidgetTester tester, Size size, {double textScale = 1}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  final day = DateTime(2026, 12, 21);

  testWidgets('scans barcode, adjusts portion, and logs meal entry', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 844));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    const product = BarcodeProduct(
      barcode: '6901234567890',
      name: '伊利纯牛奶',
      category: '豆奶',
      caloriesPer100g: 64,
      proteinPer100g: 3.2,
      fatPer100g: 3.6,
      carbsPer100g: 4.8,
      sodiumPer100g: 60,
      defaultPortionGrams: 250,
      portionLabel: '1盒',
      units: [FoodUnit(label: '盒', grams: 250)],
      source: 'barcode',
    );
    final service = _FakeBarcodeFoodService(
      db,
      (code) async => BarcodeLookupResult.foundRemote(product),
    );

    ValueChanged<String>? triggerScan;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          barcodeFoodServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => BarcodeScanScreen(
                          mealType: 'breakfast',
                          day: day,
                          scannerBuilder: (context, onDetected) {
                            triggerScan = onDetected;
                            return const Center(child: Text('StubCamera'));
                          },
                        ),
                      ),
                    );
                  },
                  child: const Text('OpenScan'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OpenScan'));
    await tester.pumpAndSettle();

    expect(find.text('扫码添加'), findsOneWidget);
    expect(find.text('StubCamera'), findsOneWidget);

    triggerScan!('6901234567890');
    await tester.pumpAndSettle();

    expect(find.text('伊利纯牛奶'), findsOneWidget);
    expect(find.textContaining('160 kcal'), findsOneWidget);
    expect(find.text('记入早餐'), findsOneWidget);

    await tester.tap(find.text('记入早餐'));
    await tester.pumpAndSettle();

    final entries = await db.getEntriesBetween(
      DateTime(2026, 12, 21),
      DateTime(2026, 12, 22),
    );
    expect(entries.length, 1);
    expect(entries.first.name, '伊利纯牛奶');
    expect(entries.first.foodId, 'barcode-6901234567890');
    expect(entries.first.grams, 250);
    expect(entries.first.calories, closeTo(160, 0.1));

    final cached = await db.getFoodById('barcode-6901234567890');
    expect(cached, isNotNull);
    expect(cached!.source, 'barcode');
  });

  testWidgets('manual lookup handles not-found and error states cleanly', (
    tester,
  ) async {
    _useViewport(tester, const Size(360, 640), textScale: 1.5);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final service = _FakeBarcodeFoodService(db, (code) async {
      if (code == '6999999999999') {
        return const BarcodeLookupResult.notFound('6999999999999');
      }
      return BarcodeLookupResult.error(code, '无法连接条码库，请检查网络或手动新建该商品');
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          barcodeFoodServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: BarcodeScanScreen(
            mealType: 'lunch',
            day: day,
            scannerBuilder: (context, onDetected) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '6999999999999');
    await tester.tap(find.text('查询'));
    await tester.pumpAndSettle();

    expect(find.text('暂未查到该条码商品'), findsOneWidget);
    expect(find.text('拍包装营养表'), findsOneWidget);
    expect(find.text('拍照识别'), findsOneWidget);
    expect(find.text('手动新建'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.enterText(find.byType(TextField).first, '6900000000001');
    await tester.tap(find.text('查询'));
    await tester.pumpAndSettle();

    expect(find.text('无法连接条码库，请检查网络或手动新建该商品'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('拍包装营养表'), findsOneWidget);
    expect(find.text('手动新建'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('not-found card opens label photo flow bound to the barcode', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 844));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final service = _FakeBarcodeFoodService(
      db,
      (code) async => BarcodeLookupResult.notFound(code),
    );
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => BarcodeScanScreen(
            mealType: 'lunch',
            day: day,
            scannerBuilder: (context, onDetected) => const SizedBox.shrink(),
          ),
        ),
        GoRoute(
          path: '/food/new',
          builder: (context, state) {
            final extra = state.extra;
            if (extra is CustomFoodDraft) {
              return CustomFoodScreen(
                existing: extra.existing,
                prefill: extra.prefill,
                barcode: extra.barcode,
                autoEstimate: extra.autoEstimate,
                autoLabel: extra.autoLabel,
                autoPhoto: extra.autoPhoto,
              );
            }
            return const CustomFoodScreen();
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          barcodeFoodServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp.router(
          theme: AppTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '6978193750023');
    await tester.tap(find.text('查询'));
    await tester.pumpAndSettle();

    expect(find.text('暂未查到该条码商品'), findsOneWidget);
    await tester.tap(find.text('拍包装营养表'));
    await tester.pumpAndSettle();

    expect(find.text('自定义食物'), findsOneWidget);
    expect(find.textContaining('拍下包装上的「营养成分表」'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
