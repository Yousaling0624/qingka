import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/app_detail_scaffold.dart';

void main() {
  testWidgets('detail scaffold shows the compact title and bottom action', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AppDetailScaffold(
          title: '每日目标',
          subtitle: '热量与宏量',
          bottomBar: FilledButton(onPressed: () {}, child: const Text('保存')),
          children: const [Text('body')],
        ),
      ),
    );

    expect(find.byKey(const Key('detail-title')), findsOneWidget);
    expect(find.text('每日目标'), findsOneWidget);
    expect(find.text('热量与宏量'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);
    expect(find.text('body'), findsOneWidget);
  });

  testWidgets('detail scaffold back affordance pops the route', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const AppDetailScaffold(title: '个人资料'),
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('个人资料'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.text('打开'), findsOneWidget);
  });

  testWidgets('detail scaffold slivers render lazily', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AppDetailScaffold(
          title: '添加食物',
          slivers: [
            SliverList.builder(
              itemCount: 400,
              itemBuilder: (_, index) =>
                  SizedBox(height: 56, child: Text('食物 $index')),
            ),
          ],
        ),
      ),
    );

    expect(find.text('食物 0'), findsOneWidget);
    expect(find.text('食物 399'), findsNothing);
  });

  testWidgets('detail title collapses into the centred bar on scroll', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AppDetailScaffold(
          title: '轻断食',
          children: [
            for (var i = 0; i < 30; i++)
              SizedBox(height: 56, child: Text('内容 $i')),
          ],
        ),
      ),
    );

    expect(find.byKey(const Key('detail-title')), findsOneWidget);
    expect(find.byKey(const Key('detail-collapsed-title')), findsNothing);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -320));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('detail-collapsed-title')), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
  });
}
