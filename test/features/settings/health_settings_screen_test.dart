import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/settings/health_settings_screen.dart';

void main() {
  testWidgets('health shows the connection card and user-facing help', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(
            (ref) => Stream.value({SettingsKeys.demoHealth: 'true'}),
          ),
          todayHealthProvider.overrideWith(
            (ref) async => HealthSummary(
              activeCalories: 350,
              steps: 6288,
              source: '演示数据',
              updatedAt: DateTime(2026, 1, 15, 17, 9),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const HealthSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('健康数据'), findsOneWidget);
    expect(find.text('Health Connect'), findsOneWidget);
    expect(find.text('演示数据'), findsOneWidget);
    expect(find.text('去授权'), findsOneWidget);
    expect(find.text('350 kcal', findRichText: true), findsOneWidget);
    expect(find.text('6,288 步', findRichText: true), findsOneWidget);
    expect(find.text('更新于 1月15日 17:09'), findsOneWidget);
    expect(find.text('使用演示数据'), findsOneWidget);
    expect(find.text('如何接入手表数据'), findsOneWidget);
    expect(find.textContaining('root'), findsNothing);
    expect(find.textContaining('Gadgetbridge'), findsNothing);

    await tester.tap(find.text('如何接入手表数据'));
    await tester.pumpAndSettle();
    expect(
      find.text('手表或手环能把步数和活动热量写入 Health Connect 时，轻卡就能读取。'),
      findsOneWidget,
    );
  });
}
