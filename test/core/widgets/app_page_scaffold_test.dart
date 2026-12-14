import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/app_page_scaffold.dart';
import 'package:qingka/core/widgets/app_tag.dart';

Widget _host({bool withActions = false}) {
  return MaterialApp(
    theme: AppTheme.light(),
    home: AppPageScaffold(
      title: '趋势',
      subtitle: '近 7 天',
      actions: withActions
          ? [IconButton(onPressed: () {}, icon: const Icon(Icons.tune_rounded))]
          : const [],
      children: [
        for (var i = 0; i < 6; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: SizedBox(height: 160, child: Text('区块 $i')),
          ),
      ],
    ),
  );
}

void main() {
  testWidgets('renders the large title and subtitle', (tester) async {
    await tester.pumpWidget(_host());

    final large = tester.widget<Text>(
      find.byKey(const Key('page-large-title')),
    );
    expect(large.data, '趋势');
    expect(large.style?.fontSize, 34);
    expect(find.text('近 7 天'), findsOneWidget);
  });

  testWidgets('collapsed bar fades in after scrolling', (tester) async {
    await tester.pumpWidget(_host());

    AnimatedOpacity bar() =>
        tester.widget(find.byKey(const Key('page-collapsed-bar')));
    expect(bar().opacity, 0);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -240));
    await tester.pumpAndSettle();

    expect(bar().opacity, 1);
    final collapsed = tester.widget<Text>(find.text('趋势'));
    expect(collapsed.style?.fontSize, 17);
  });

  testWidgets('actions appear beside the title', (tester) async {
    await tester.pumpWidget(_host(withActions: true));

    expect(find.byIcon(Icons.tune_rounded), findsNWidgets(2));
  });

  testWidgets('renders an optional title suffix and second subtitle line', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const AppPageScaffold(
          title: '晚上好',
          titleSuffix: Icon(
            Icons.auto_awesome_rounded,
            key: Key('title-suffix'),
          ),
          subtitle: '1月15日 周四',
          subtitleSecondary: '蛋白质还差 38g，晚餐加一份鸡胸或豆腐。',
          children: [SizedBox(height: 400)],
        ),
      ),
    );

    expect(find.byKey(const Key('title-suffix')), findsOneWidget);
    final tip = tester.widget<Text>(
      find.byKey(const Key('page-secondary-subtitle')),
    );
    expect(tip.data, '蛋白质还差 38g，晚餐加一份鸡胸或豆腐。');
    expect(tip.maxLines, 2);
  });

  testWidgets('bottom inset uses the shell padding without double counting', (
    tester,
  ) async {
    const navHeight = 120.0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
          extendBody: true,
          bottomNavigationBar: SizedBox(height: navHeight),
          body: AppPageScaffold(title: '首页', children: [SizedBox(height: 800)]),
        ),
      ),
    );

    final padding = tester
        .widget<SliverPadding>(find.byType(SliverPadding))
        .padding
        .resolve(TextDirection.ltr);
    expect(padding.bottom, navHeight + AppMetrics.pageBottomGap);
  });

  testWidgets('long greeting and tip wrap instead of truncating', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const AppPageScaffold(
          title: '晚上好，今天也辛苦啦',
          subtitle: '12月13日 周日',
          subtitleSecondary: '今天还没记录，睡前简单记一笔就好。蛋白质还差一点，晚餐加鸡胸或豆腐。',
          actions: [AppTag(label: '第 2 天', icon: Icons.eco_rounded)],
          children: [SizedBox(height: 400)],
        ),
      ),
    );

    final title = tester.renderObject<RenderParagraph>(
      find.byKey(const Key('page-large-title')),
    );
    expect(title.didExceedMaxLines, isFalse);
    final tip = tester.renderObject<RenderParagraph>(
      find.byKey(const Key('page-secondary-subtitle')),
    );
    expect(tip.didExceedMaxLines, isFalse);
  });
}
