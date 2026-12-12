import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/trends/trends_screen.dart';

import '../../support/fixtures.dart';

void main() {
  testWidgets('trends switches ranges without empty placeholders flickering', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    final summaries = [
      for (var i = 29; i >= 0; i--)
        DaySummary(
          day: day.subtract(Duration(days: i)),
          intake: 1500,
          burn: 2100,
          deficit: 600,
          activeCalories: 300,
        ),
    ];
    final weights = [
      WeightLog(
        id: 'weight-1',
        weightKg: 75.2,
        loggedAt: day.subtract(const Duration(days: 6)),
        note: '',
        createdAt: day,
      ),
      WeightLog(
        id: 'weight-2',
        weightKg: 74.6,
        loggedAt: day.subtract(const Duration(days: 2)),
        note: '',
        createdAt: day,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          daySummariesProvider.overrideWith((ref) async => summaries),
          weightLogsProvider.overrideWith((ref) => Stream.value(weights)),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TrendsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('趋势'), findsOneWidget);
    expect(find.text('7 天'), findsOneWidget);
    expect(find.text('14 天'), findsOneWidget);
    expect(find.text('30 天'), findsOneWidget);
    expect(find.text('平均摄入'), findsOneWidget);
    expect(find.text('体重趋势'), findsOneWidget);
    expect(find.text('每日热量缺口'), findsOneWidget);

    await tester.tap(find.text('7 天'));
    await tester.pumpAndSettle();
    expect(find.text('近 7 天 · 缺口为正表示在减脂区间'), findsOneWidget);

    await tester.tap(find.text('30 天'));
    await tester.pumpAndSettle();
    expect(find.text('近 30 天 · 缺口为正表示在减脂区间'), findsOneWidget);
  });
}
