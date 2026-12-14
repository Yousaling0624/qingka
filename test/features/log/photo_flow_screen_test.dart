import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/log/photo_flow_screen.dart';

class _FakeAiService extends AiService {
  _FakeAiService(this.result);

  final AiFoodResult result;

  @override
  AiFoodResult mockResult() => result;
}

AiFoodResult _demoResult() {
  return const AiFoodResult(
    mock: true,
    items: [
      AiFoodItem(
        name: '宫保鸡丁',
        grams: 200,
        calories: 400,
        proteinG: 30,
        fatG: 24,
        carbsG: 16,
        sodiumMg: 1400,
        confidence: 0.8,
        gramsMin: 160,
        gramsMax: 260,
        caloriesMin: 320,
        caloriesMax: 480,
        assumptions: ['按餐馆做法估算'],
        components: [
          AiFoodItem(
            name: '鸡丁',
            grams: 120,
            calories: 240,
            proteinG: 20,
            fatG: 14,
            carbsG: 6,
            sodiumMg: 900,
          ),
        ],
      ),
    ],
  );
}

Future<void> _pumpPhotoFlow(
  WidgetTester tester, {
  AppDatabase? db,
  Size size = const Size(390, 1800),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        aiServiceProvider.overrideWithValue(_FakeAiService(_demoResult())),
        if (db != null) databaseProvider.overrideWithValue(db),
      ],
      child: MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.light(),
        home: const Scaffold(body: SizedBox.shrink()),
      ),
    ),
  );
  navigatorKey.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) =>
          PhotoFlowScreen(mealType: 'lunch', day: DateTime(2026, 1, 15)),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('先用演示识别看看'));
  await tester.pumpAndSettle();
}

TextField _field(WidgetTester tester, String label) {
  return tester
      .widgetList<TextField>(find.byType(TextField))
      .firstWhere((field) => field.decoration?.labelText == label);
}

void main() {
  testWidgets('edit sheet recalculates nutrition when portion changes', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await _pumpPhotoFlow(tester, db: db);

    await tester.tap(find.text('宫保鸡丁'));
    await tester.pumpAndSettle();

    expect(find.text('修改识别结果'), findsOneWidget);
    expect(_field(tester, '份量').controller!.text, '200');
    expect(_field(tester, '热量').controller!.text, '400');
    expect(_field(tester, '蛋白').controller!.text, '30');
    expect(_field(tester, '脂肪').controller!.text, '24');
    expect(_field(tester, '碳水').controller!.text, '16');
    expect(_field(tester, '钠').controller!.text, '1400');

    final grams = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '份量',
    );
    await tester.enterText(grams, '300');
    await tester.pump();
    expect(_field(tester, '热量').controller!.text, '600');
    expect(_field(tester, '蛋白').controller!.text, '45');
    expect(_field(tester, '脂肪').controller!.text, '36');
    expect(_field(tester, '碳水').controller!.text, '24');
    expect(_field(tester, '钠').controller!.text, '2100');

    // A manual nutrition edit is kept when the portion changes again.
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == '热量',
      ),
      '999',
    );
    await tester.pump();
    expect(find.text('按份量重算'), findsOneWidget);
    await tester.enterText(grams, '100');
    await tester.pump();
    expect(_field(tester, '热量').controller!.text, '999');

    // Explicit recalculation uses the original baseline at the new portion.
    await tester.tap(find.text('按份量重算'));
    await tester.pump();
    expect(_field(tester, '热量').controller!.text, '200');
    expect(_field(tester, '蛋白').controller!.text, '15');
    expect(_field(tester, '脂肪').controller!.text, '12');
    expect(_field(tester, '碳水').controller!.text, '8');
    expect(_field(tester, '钠').controller!.text, '700');

    await tester.tap(find.text('保存修改'));
    await tester.pumpAndSettle();

    expect(find.text('100 g'), findsOneWidget);
    expect(find.text('200 kcal'), findsNWidgets(2));
    expect(find.text('蛋白 15g · 脂肪 12g · 碳水 8g'), findsOneWidget);
    expect(find.text('份量 80–130g · 热量 160–240 kcal'), findsOneWidget);

    // Components stay proportional to the edited portion.
    await tester.tap(find.textContaining('包含 1 项'));
    await tester.pump();
    expect(find.text('鸡丁'), findsOneWidget);
    expect(find.text('60 g · 120 kcal'), findsOneWidget);

    await tester.tap(find.textContaining('保存到午餐'));
    await tester.pumpAndSettle();
    final rows = await db.select(db.mealEntries).get();
    expect(rows, hasLength(1));
    final saved = rows.single;
    expect(saved.grams, 100);
    expect(saved.calories, 200);
    expect(saved.proteinG, 15);
    expect(saved.fatG, 12);
    expect(saved.carbsG, 8);
    expect(saved.sodiumMg, 700);
  });

  testWidgets('portion dialog on the card scales nutrition and ranges', (
    tester,
  ) async {
    await _pumpPhotoFlow(tester);

    await tester.tap(find.text('200 g'));
    await tester.pumpAndSettle();
    expect(find.text('修改 宫保鸡丁 的份量'), findsOneWidget);

    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == '可食部分',
      ),
      '300',
    );
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(find.text('300 g'), findsOneWidget);
    expect(find.text('600 kcal'), findsNWidgets(2));
    expect(find.text('蛋白 45g · 脂肪 36g · 碳水 24g'), findsOneWidget);
    expect(find.text('份量 240–390g · 热量 480–720 kcal'), findsOneWidget);

    await tester.tap(find.textContaining('包含 1 项'));
    await tester.pump();
    expect(find.text('180 g · 360 kcal'), findsOneWidget);
  });

  testWidgets('edit sheet fits a small screen at 1.5x text scale', (
    tester,
  ) async {
    await _pumpPhotoFlow(tester, size: const Size(360, 640), textScale: 1.5);

    await tester.tap(find.text('宫保鸡丁'));
    await tester.pumpAndSettle();

    expect(find.text('修改识别结果'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
