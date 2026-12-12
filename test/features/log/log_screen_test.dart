import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/utils/nutrition.dart';
import 'package:qingka/features/log/log_screen.dart';

void main() {
  testWidgets('log page shows four compact empty meal cards', (tester) async {
    tester.view.physicalSize = const Size(360, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          todayEntriesProvider.overrideWith(
            (ref) => Stream.value(const <MealEntry>[]),
          ),
          macroTargetsProvider.overrideWith(
            (ref) => const MacroTargets(
              calories: 1800,
              proteinG: 120,
              fatG: 60,
              carbsG: 195,
              sodiumMg: 2000,
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: LogScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('早餐'), findsOneWidget);
    expect(find.text('午餐'), findsOneWidget);
    expect(find.text('晚餐'), findsOneWidget);
    expect(find.text('加餐'), findsOneWidget);

    // Empty meals are compressed to a single "还没记录" line; the old repeated
    // hint and the page-level camera/manual buttons are gone.
    expect(find.text('还没记录'), findsNWidgets(4));
    expect(find.text('点右上角 + 记录这一餐'), findsNothing);
    expect(find.text('拍照记录'), findsNothing);
    expect(find.text('手动添加'), findsNothing);

    // Summary shows intake / target / remaining with a thin progress bar.
    expect(find.text('摄入'), findsOneWidget);
    expect(find.text('目标'), findsOneWidget);
    expect(find.text('剩余'), findsOneWidget);
    expect(find.textContaining('1800'), findsNWidgets(2));
  });

  testWidgets('log summary shows 暂无 when no targets are set', (tester) async {
    tester.view.physicalSize = const Size(360, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          todayEntriesProvider.overrideWith(
            (ref) => Stream.value(const <MealEntry>[]),
          ),
          macroTargetsProvider.overrideWithValue(null),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: LogScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('暂无'), findsNWidgets(2));
  });
}
