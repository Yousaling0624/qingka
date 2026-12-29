import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/utils/nutrition.dart';
import 'package:qingka/features/log/log_screen.dart';

const _budget = DailyEnergyBudget(
  bmr: 1900,
  activeCalories: 400,
  plannedDeficit: 500,
  intake: 0,
  sex: 'male',
);

final _day = DateTime(2026, 1, 15, 9, 18);

class _FixedDayNotifier extends SelectedDayNotifier {
  @override
  DateTime build() => _day;
}

Future<void> _seedFoodAndEntry(
  AppDatabase db, {
  required double snapshotUnitGrams,
  required double foodUnitGrams,
  double amount = 4,
}) async {
  await db.addCustomFood(
    FoodsCompanion.insert(
      id: 'porridge',
      name: '皮蛋瘦肉粥',
      category: '汤粥',
      caloriesPer100g: 40,
      proteinPer100g: 2.5,
      fatPer100g: 1.2,
      carbsPer100g: 5.0,
      sodiumPer100g: 180,
      defaultPortionGrams: const Value(300),
      portionLabel: const Value('1碗'),
      unitsJson: Value('[{"label":"碗","grams":$foodUnitGrams}]'),
      source: const Value('curated'),
    ),
  );
  final grams = amount * snapshotUnitGrams;
  final ratio = grams / 100;
  await db.addMealEntry(
    MealEntriesCompanion.insert(
      id: 'entry-1',
      eatenAt: _day,
      mealType: 'breakfast',
      foodId: const Value('porridge'),
      name: '皮蛋瘦肉粥',
      grams: grams,
      unitLabel: const Value('碗'),
      unitGrams: Value(snapshotUnitGrams),
      unitAmount: Value(amount),
      calories: 40 * ratio,
      proteinG: 2.5 * ratio,
      fatG: 1.2 * ratio,
      carbsG: 5.0 * ratio,
      sodiumMg: 180 * ratio,
    ),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> pumpLog(
    WidgetTester tester,
    List<MealEntry> Function() currentEntries,
  ) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(() => _day),
          selectedDayProvider.overrideWith(_FixedDayNotifier.new),
          todayEntriesProvider.overrideWith(
            (ref) => Stream.value(currentEntries()),
          ),
          previousDayEntriesProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          dailyEnergyBudgetProvider.overrideWithValue(_budget),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: LogScreen()),
        ),
      ),
    );
    await _settle(tester);
  }

  Future<void> openEdit(WidgetTester tester) async {
    await tester.tap(find.text('皮蛋瘦肉粥'));
    await _settle(tester);
    expect(find.text('修改记录'), findsOneWidget);
  }

  Finder amountField() => find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == '份量',
  );

  TextField amountText(WidgetTester tester) =>
      tester.widget<TextField>(amountField());

  TextField unitGramsText(WidgetTester tester) =>
      tester.widget<TextField>(find.byKey(const Key('unit-grams-input')));

  TextField caloriesText(WidgetTester tester) => tester
      .widgetList<TextField>(find.byType(TextField))
      .firstWhere((f) => f.decoration?.labelText == '热量');

  testWidgets(
    'edit sheet edits 1碗 grams, rescales nutrition and persists snapshot',
    (tester) async {
      await tester.runAsync(
        () => _seedFoodAndEntry(db, snapshotUnitGrams: 300, foodUnitGrams: 250),
      );
      var entries = (await tester.runAsync(
        () => db.watchEntriesForDay(_day).first,
      ))!;
      await pumpLog(tester, () => entries);
      await openEdit(tester);

      // Snapshot (300 g) is preserved on open even though library default is 250 g.
      expect(amountText(tester).controller!.text, '4');
      expect(unitGramsText(tester).controller!.text, '300');
      expect(find.text('≈ 1200 g'), findsOneWidget);
      final initialCalories = double.parse(
        caloriesText(tester).controller!.text,
      );

      // Edit per-bowl grams 300 -> 350: 4 * 350 = 1400 g, nutrition rescales.
      await tester.enterText(find.byKey(const Key('unit-grams-input')), '350');
      await tester.pump();
      expect(find.text('≈ 1400 g'), findsOneWidget);
      final scaledCalories = double.parse(
        caloriesText(tester).controller!.text,
      );
      expect(scaledCalories, closeTo(initialCalories * (1400 / 1200), 0.001));

      // Save and verify DB snapshot + food library default untouched.
      await tester.tap(find.text('保存'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await _settle(tester);
      expect(find.text('修改记录'), findsNothing);

      final savedRows = (await tester.runAsync(
        () => db.watchEntriesForDay(_day).first,
      ))!;
      final saved = savedRows.single;
      expect(saved.grams, closeTo(1400, 0.001));
      expect(saved.unitLabel, '碗');
      expect(saved.unitGrams, 350);
      expect(saved.unitAmount, 4);
      expect(saved.calories, closeTo(scaledCalories, 0.001));

      final food = (await tester.runAsync(() => db.getFoodById('porridge')))!;
      expect(food.unitsJson, '[{"label":"碗","grams":250.0}]');
      expect(food.defaultPortionGrams, 300);

      // Re-open from updated DB row: 1碗 = 350 g and total ≈ 1400 g restore.
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester);
      entries = [saved];
      await pumpLog(tester, () => entries);
      await openEdit(tester);
      expect(amountText(tester).controller!.text, '4');
      expect(unitGramsText(tester).controller!.text, '350');
      expect(find.text('≈ 1400 g'), findsOneWidget);
      expect(
        double.parse(caloriesText(tester).controller!.text),
        closeTo(saved.calories, 0.01),
      );
    },
  );

  testWidgets(
    'unit switching preserves physical grams and per-unit overrides',
    (tester) async {
      await tester.runAsync(
        () => _seedFoodAndEntry(
          db,
          snapshotUnitGrams: 300,
          foodUnitGrams: 300,
          amount: 2,
        ),
      );
      final entries = (await tester.runAsync(
        () => db.watchEntriesForDay(_day).first,
      ))!;
      await pumpLog(tester, () => entries);
      await openEdit(tester);

      await tester.enterText(find.byKey(const Key('unit-grams-input')), '400');
      await tester.pump();
      expect(find.text('≈ 800 g'), findsOneWidget);

      // Switch to 克 -> 800 g physical portion preserved.
      await tester.tap(find.text('克').first);
      await tester.pump();
      expect(amountText(tester).controller!.text, '800');
      expect(find.byKey(const Key('unit-grams-input')), findsNothing);

      // Switch back to 碗 -> keeps the user's 400 g per-bowl override, 2 碗.
      await tester.tap(find.text('碗').first);
      await tester.pump();
      expect(unitGramsText(tester).controller!.text, '400');
      expect(amountText(tester).controller!.text, '2');
      expect(find.text('≈ 800 g'), findsOneWidget);
    },
  );

  testWidgets('manual nutrition and invalid unit grams behave consistently', (
    tester,
  ) async {
    await tester.runAsync(
      () => _seedFoodAndEntry(db, snapshotUnitGrams: 300, foodUnitGrams: 300),
    );
    final entries = (await tester.runAsync(
      () => db.watchEntriesForDay(_day).first,
    ))!;
    await pumpLog(tester, () => entries);
    await openEdit(tester);

    final caloriesFinder = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '热量',
    );
    await tester.enterText(caloriesFinder, '999');
    await tester.pump();
    expect(find.text('按份量重算'), findsOneWidget);

    // Manual nutrition is not overwritten by unit gram changes.
    await tester.enterText(find.byKey(const Key('unit-grams-input')), '400');
    await tester.pump();
    expect(caloriesText(tester).controller!.text, '999');
    expect(find.text('≈ 1600 g'), findsOneWidget);

    // Explicit recalc restores proportional nutrition for 1600 g.
    await tester.tap(find.text('按份量重算'));
    await tester.pump();
    expect(
      double.parse(caloriesText(tester).controller!.text),
      closeTo(480 * (1600 / 1200), 0.001),
    );

    // Zero / empty per-unit grams blocks saving with an error message.
    await tester.enterText(find.byKey(const Key('unit-grams-input')), '0');
    await tester.pump();
    expect(find.textContaining('每单位克重至少'), findsOneWidget);
    final saveButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '保存'),
    );
    expect(saveButton.onPressed, isNull);

    await tester.enterText(find.byKey(const Key('unit-grams-input')), '');
    await tester.pump();
    final saveButtonEmpty = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '保存'),
    );
    expect(saveButtonEmpty.onPressed, isNull);
  });
}
