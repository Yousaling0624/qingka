import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/theme/glass.dart';
import 'package:qingka/core/widgets/app_page_scaffold.dart';
import 'package:qingka/core/widgets/app_tag.dart';
import 'package:soft_edge_blur/soft_edge_blur.dart';

Widget _host({
  bool withActions = false,
  ScrollController? controller,
  String title = '趋势',
  String? subtitle = '近 7 天',
  String? subtitleSecondary,
  Future<void> Function()? onRefresh,
}) {
  return MaterialApp(
    theme: AppTheme.light(),
    home: AppPageScaffold(
      controller: controller,
      title: title,
      subtitle: subtitle,
      subtitleSecondary: subtitleSecondary,
      onRefresh: onRefresh,
      actions: withActions
          ? [
              const AppTag(
                key: Key('header-tag'),
                label: '第 2 天',
                icon: Icons.eco_rounded,
              ),
            ]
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
  setUp(() => reduceGlassNotifier.value = false);
  tearDown(() => reduceGlassNotifier.value = false);

  testWidgets('blur leaves equal gaps above and below the title block', (
    tester,
  ) async {
    const statusTop = 24.0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const MediaQuery(
          data: MediaQueryData(padding: EdgeInsets.only(top: statusTop)),
          child: AppPageScaffold(
            title: '首页',
            children: [SizedBox(height: 800)],
          ),
        ),
      ),
    );

    final blur = tester.widget<SoftEdgeBlur>(find.byType(SoftEdgeBlur));
    expect(blur.edges, hasLength(1));
    final edge = blur.edges.single;
    expect(edge.type, EdgeType.topEdge);
    final titleRect = tester.getRect(find.byKey(const Key('page-large-title')));
    // The gap from the status bar to the text equals the gap from the text to
    // the bottom of the blur.
    expect(
      edge.size,
      closeTo(titleRect.bottom + (titleRect.top - statusTop), 0.01),
    );
    expect(edge.size, greaterThan(titleRect.bottom));
    expect(edge.sigma, AppMetrics.headerBlurSigma);
    expect(edge.controlPoints.map((p) => p.position), [
      0,
      AppMetrics.headerBlurFadeStart,
      1,
    ]);
    expect(edge.controlPoints.map((p) => p.type), [
      ControlPointType.visible,
      ControlPointType.visible,
      ControlPointType.transparent,
    ]);
    expect(
      find.descendant(
        of: find.byType(SoftEdgeBlur),
        matching: find.byType(CustomScrollView),
      ),
      findsOneWidget,
    );
  });

  testWidgets('renders the large title, subtitle and blur header', (
    tester,
  ) async {
    await tester.pumpWidget(_host());

    final large = tester.widget<Text>(
      find.byKey(const Key('page-large-title')),
    );
    expect(large.data, '趋势');
    expect(large.style?.fontSize, 40);
    expect(find.text('近 7 天'), findsOneWidget);

    final blur = tester.widget<SoftEdgeBlur>(find.byType(SoftEdgeBlur));
    final titleRect = tester.getRect(find.byKey(const Key('page-large-title')));
    final subtitleRect = tester.getRect(find.text('近 7 天'));
    // The gap from the status bar to the text equals the gap from the text to
    // the bottom of the blur.
    expect(
      blur.edges.single.size,
      closeTo(subtitleRect.bottom + (titleRect.top - 0), 0.01),
    );
    expect(blur.edges.single.size, greaterThan(subtitleRect.bottom));
    expect(blur.edges.single.sigma, AppMetrics.headerBlurSigma);
    expect(find.byKey(const Key('header-blur-scrim')), findsOneWidget);

    // The scrim uses the current theme background, not a literal colour, and
    // its last stop is fully transparent.
    final tokens = AppTheme.light().extension<AppTokens>()!;
    final scrim = tester.widget<DecoratedBox>(
      find.byKey(const Key('header-blur-scrim')),
    );
    final gradient =
        (scrim.decoration as BoxDecoration).gradient! as LinearGradient;
    expect(
      gradient.colors.first,
      tokens.background.withValues(
        alpha: AppMetrics.headerScrimOpacities.first,
      ),
    );
    expect(gradient.stops, AppMetrics.headerScrimStops);
    expect(gradient.colors.last.a, 0);
  });

  testWidgets('blur collapses to the compact bar when scrolled', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_host(controller: controller));
    final expandedHeight = tester
        .widget<SoftEdgeBlur>(find.byType(SoftEdgeBlur))
        .edges
        .single
        .size;

    controller.jumpTo(40);
    await tester.pump();
    final midHeight = tester
        .widget<SoftEdgeBlur>(find.byType(SoftEdgeBlur))
        .edges
        .single
        .size;
    expect(midHeight, lessThan(expandedHeight));
    expect(
      midHeight,
      greaterThan(AppMetrics.collapsedBarHeight + AppMetrics.headerBlurFade),
    );

    controller.jumpTo(400);
    await tester.pump();
    final edge = tester
        .widget<SoftEdgeBlur>(find.byType(SoftEdgeBlur))
        .edges
        .single;
    expect(
      edge.size,
      closeTo(AppMetrics.collapsedBarHeight + AppMetrics.headerBlurFade, 0.01),
    );
    expect(edge.size, lessThan(expandedHeight));
    expect(
      tester.getSize(find.byKey(const Key('header-blur-scrim'))).height,
      closeTo(edge.size, 0.01),
    );
    final collapsedTitleRect = tester.getRect(
      find.byKey(const Key('page-large-title')),
    );
    expect(edge.size, greaterThan(collapsedTitleRect.bottom));
  });

  testWidgets('blur-off removes the soft edge and strengthens the scrim', (
    tester,
  ) async {
    await tester.pumpWidget(_host());
    expect(find.byType(SoftEdgeBlur), findsOneWidget);

    reduceGlassNotifier.value = true;
    await tester.pump();

    expect(find.byType(SoftEdgeBlur), findsNothing);
    expect(find.byType(CustomScrollView), findsOneWidget);
    final tokens = AppTheme.light().extension<AppTokens>()!;
    final scrim = tester.widget<DecoratedBox>(
      find.byKey(const Key('header-blur-scrim')),
    );
    final gradient =
        (scrim.decoration as BoxDecoration).gradient! as LinearGradient;
    expect(gradient.colors, [
      for (final opacity in AppMetrics.headerScrimFallbackOpacities)
        tokens.background.withValues(alpha: opacity),
    ]);
    expect(gradient.colors.first.a, greaterThan(0.9));
    expect(gradient.colors.last.a, 0);
  });

  testWidgets(
    'collapses one left-aligned title and removes subtitles halfway',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(_host(withActions: true, controller: controller));

      Text title() =>
          tester.widget<Text>(find.byKey(const Key('page-large-title')));

      expect(title().style?.fontSize, 40);
      expect(find.byKey(const Key('header-tag')), findsOneWidget);
      expect(find.text('近 7 天'), findsOneWidget);
      final expandedLeft = tester
          .getRect(find.byKey(const Key('page-large-title')))
          .left;

      // 40% of the way through the collapse: the subtitle is still laid out but
      // fading, the title is smaller and there is still only one tag instance.
      controller.jumpTo(40);
      await tester.pump();
      expect(title().style!.fontSize, lessThan(40));
      expect(title().style!.fontSize, greaterThan(20));
      expect(find.byKey(const Key('header-tag')), findsOneWidget);
      expect(find.text('近 7 天'), findsOneWidget);

      // Halfway through the collapse the subtitle leaves the layout entirely.
      controller.jumpTo(60);
      await tester.pump();
      expect(find.text('近 7 天'), findsNothing);
      expect(find.byKey(const Key('header-tag')), findsOneWidget);

      // Fully collapsed: 20sp left-aligned bar title, one tag, no second title.
      controller.jumpTo(240);
      await tester.pump();
      expect(title().style?.fontSize, 20);
      expect(title().maxLines, 1);
      expect(find.byKey(const Key('header-tag')), findsOneWidget);
      expect(find.text('近 7 天'), findsNothing);
      expect(find.byKey(const Key('page-collapsed-bar')), findsNothing);

      final collapsedRect = tester.getRect(
        find.byKey(const Key('page-large-title')),
      );
      expect(collapsedRect.left, closeTo(expandedLeft, 0.01));
      expect(collapsedRect.top, greaterThanOrEqualTo(0));
      expect(
        collapsedRect.bottom,
        lessThanOrEqualTo(AppMetrics.collapsedBarHeight),
      );
    },
  );

  testWidgets('mid-scroll title and tag never overlap', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_host(withActions: true, controller: controller));

    for (final offset in [0.0, 30.0, 60.0, 90.0, 140.0, 240.0]) {
      controller.jumpTo(offset);
      await tester.pump();
      final titleRect = tester.getRect(
        find.byKey(const Key('page-large-title')),
      );
      final tagRect = tester.getRect(find.byKey(const Key('header-tag')));
      expect(
        titleRect.overlaps(tagRect),
        isFalse,
        reason: 'title and tag overlap at offset $offset',
      );
      expect(find.byKey(const Key('page-large-title')), findsOneWidget);
      expect(find.byKey(const Key('header-tag')), findsOneWidget);
    }
  });

  testWidgets('actions are rendered exactly once', (tester) async {
    await tester.pumpWidget(_host(withActions: true));

    expect(find.byKey(const Key('header-tag')), findsOneWidget);
    expect(find.text('第 2 天'), findsOneWidget);
  });

  testWidgets('refresh indicator paints above the blur, scrim and title', (
    tester,
  ) async {
    await tester.pumpWidget(_host(onRefresh: () async {}));

    final refreshFinder = find.byType(RefreshIndicator);
    expect(refreshFinder, findsOneWidget);
    expect(
      find.descendant(of: refreshFinder, matching: find.byType(SoftEdgeBlur)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: refreshFinder,
        matching: find.byKey(const Key('page-large-title')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(SoftEdgeBlur), matching: refreshFinder),
      findsNothing,
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, 200));
    await tester.pump();
    final progressFinder = find.byType(RefreshProgressIndicator);
    expect(progressFinder, findsOneWidget);
    expect(
      find.descendant(of: find.byType(SoftEdgeBlur), matching: progressFinder),
      findsNothing,
    );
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

  testWidgets('adapts to small, regular and tablet sizes with scaled text', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final (size, scaler, dark) in const [
      (Size(360, 640), 1.0, false),
      (Size(390, 844), 1.0, true),
      (Size(800, 1280), 1.5, false),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;

      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? AppTheme.dark() : AppTheme.light(),
          home: MediaQuery.withClampedTextScaling(
            minScaleFactor: scaler,
            maxScaleFactor: scaler,
            child: const AppPageScaffold(
              title: '晚上好，今天也辛苦啦',
              subtitle: '12月13日 周日',
              subtitleSecondary: '今天还没记录，睡前简单记一笔就好。蛋白质还差一点，晚餐加鸡胸或豆腐。',
              actions: [
                AppTag(
                  key: Key('header-tag'),
                  label: '第 2 天',
                  icon: Icons.eco_rounded,
                ),
              ],
              children: [SizedBox(height: 400)],
            ),
          ),
        ),
      );

      expect(
        tester.takeException(),
        isNull,
        reason: 'layout overflow at $size with text scale $scaler',
      );
      expect(find.byKey(const Key('page-large-title')), findsOneWidget);
      expect(find.byKey(const Key('header-tag')), findsOneWidget);
      expect(find.byType(SoftEdgeBlur), findsOneWidget);
    }
  });

  testWidgets('content starts below the title and scrolls under the header', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_host(controller: controller));

    final titleBottom = tester
        .getRect(find.byKey(const Key('page-large-title')))
        .bottom;
    final firstBlockTop = tester.getRect(find.text('区块 0')).top;
    expect(firstBlockTop, greaterThan(titleBottom));

    controller.jumpTo(40);
    await tester.pump();
    expect(
      tester.getRect(find.text('区块 0')).top,
      closeTo(firstBlockTop - 40, 0.5),
    );
    expect(find.byType(SoftEdgeBlur), findsOneWidget);
  });
}
