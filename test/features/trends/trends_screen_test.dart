import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/utils/dates.dart';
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

    final day = startOfDay(DateTime.now());
    final summaries = [
      for (var i = 29; i >= 0; i--)
        DaySummary(
          day: day.subtract(Duration(days: i)),
          intake: i < 7 ? 1800 : 1200,
          burn: i < 7 ? 2500 : 1700,
          deficit: i < 7 ? 700 : 500,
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
          plannedDeficitProvider.overrideWithValue(500),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TrendsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final title = tester.widget<Text>(
      find.byKey(const Key('page-large-title')),
    );
    expect(title.data, '趋势');
    expect(find.text('7 天'), findsOneWidget);
    expect(find.text('14 天'), findsOneWidget);
    expect(find.text('30 天'), findsOneWidget);
    expect(find.text('近 14 天 · 实际缺口 = 消耗 − 摄入'), findsOneWidget);
    expect(find.text('平均摄入'), findsOneWidget);
    expect(find.text('平均实际缺口'), findsOneWidget);
    expect(find.text('体重趋势'), findsOneWidget);
    expect(find.text('每日热量缺口'), findsOneWidget);
    expect(find.text('1500'), findsOneWidget);
    expect(find.text('600'), findsOneWidget);
    expect(find.text('—'), findsNothing);

    await tester.tap(find.text('7 天'));
    await tester.pump();
    expect(find.text('近 7 天 · 实际缺口 = 消耗 − 摄入'), findsOneWidget);
    expect(find.text('1800'), findsOneWidget);
    expect(find.text('700'), findsOneWidget);
    expect(find.text('—'), findsNothing);
    await tester.pumpAndSettle();

    await tester.tap(find.text('30 天'));
    await tester.pump();
    expect(find.text('近 30 天 · 实际缺口 = 消耗 − 摄入'), findsOneWidget);
    expect(find.text('1340'), findsOneWidget);
    expect(find.text('547'), findsOneWidget);
    expect(find.text('—'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('trends shows the weight empty hint and record pill', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
          daySummariesProvider.overrideWith(
            (ref) async => const <DaySummary>[],
          ),
          weightLogsProvider.overrideWith(
            (ref) => Stream.value(const <WeightLog>[]),
          ),
          plannedDeficitProvider.overrideWithValue(0),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TrendsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('还没有体重记录'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '记录体重'), findsOneWidget);
    expect(find.text('每日热量缺口'), findsOneWidget);
    expect(find.text('记录饮食后这里会出现柱子'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(2));
  });
}
