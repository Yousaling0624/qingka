import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/bento.dart';
import 'package:qingka/features/settings/fasting_settings_screen.dart';

void main() {
  testWidgets('fasting save unlocks only after edits and the tip expands', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const plan = FastingPlan(enabled: true, startHour: 12);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          fastingPlanProvider.overrideWithValue(plan),
          nowProvider.overrideWith(
            (ref) => Stream.value(DateTime(2026, 1, 15, 13)),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const FastingSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('进食窗口中 · 剩 7:00'), findsOneWidget);
    expect(find.text('16:8 表示每天 16 小时断食、8 小时进食。'), findsOneWidget);
    expect(find.text('早餐 30% · 午餐 40% · 晚餐 30%'), findsOneWidget);
    expect(find.text('第一餐 40–50% · 第二餐 50–60%'), findsOneWidget);
    expect(find.text('18:6'), findsNothing);
    expect(find.text('14:10'), findsNothing);
    expect(find.text('20:4'), findsNothing);
    expect(find.textContaining('孕期'), findsNothing);

    PillButton saveButton() =>
        tester.widget<PillButton>(find.widgetWithText(PillButton, '保存设置'));

    expect(saveButton().onPressed, isNull);

    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    expect(find.textContaining('孕期'), findsOneWidget);

    await tester.tap(find.text('吃两餐'));
    await tester.pumpAndSettle();

    expect(find.textContaining('13:00'), findsWidgets);
    expect(find.textContaining('19:00'), findsWidgets);
    expect(saveButton().onPressed, isNotNull);
  });
}
