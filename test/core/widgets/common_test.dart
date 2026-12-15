import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/common.dart';

void main() {
  testWidgets('showAppSnack with action auto-dismisses after its duration', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showAppSnack(
                  context,
                  '已添加 鸡蛋',
                  action: SnackBarAction(label: '撤销', onPressed: () {}),
                ),
                child: const Text('show'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('已添加 鸡蛋'), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);

    // Duration is 4s with an action; it must not persist until manual swipe.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('已添加 鸡蛋'), findsNothing);
  });

  testWidgets('showAppSnack without action auto-dismisses after 2s', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showAppSnack(context, '已保存'),
                child: const Text('show'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('已保存'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsNothing);
  });
}
