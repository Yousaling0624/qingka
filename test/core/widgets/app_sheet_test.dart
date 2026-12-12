import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/theme/glass.dart';
import 'package:qingka/core/widgets/common.dart';

void main() {
  testWidgets('solid sheet opens without paint assertions', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () =>
                    showAppSheet<void>(context, const Text('轻断食设置')),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.byType(AppSheet), findsOneWidget);
    expect(find.text('轻断食设置'), findsOneWidget);
  });
}
