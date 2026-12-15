import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:soft_edge_blur/soft_edge_blur.dart';

import '../theme/app_motion.dart';
import '../theme/app_tokens.dart';
import '../theme/glass.dart';

/// Root-tab page frame with a collapsing large title.
///
/// Content scrolls edge-to-edge and gets a soft top-edge blur (via the
/// `soft_edge_blur` package) that is strongest at the top and fades to sharp
/// content at the bottom of the header. A single title layer floats above it
/// and interpolates from the 40sp large title to the 20sp left-aligned bar
/// title, so the expanded and collapsed states never render two titles at
/// once. Subtitles fade out before the title reaches the bar and leave the
/// layout at the halfway point.
class AppPageScaffold extends StatefulWidget {
  const AppPageScaffold({
    super.key,
    required this.title,
    this.titleSuffix,
    this.subtitle,
    this.subtitleSecondary,
    this.actions = const [],
    this.children = const [],
    this.onRefresh,
    this.horizontalPadding = true,
    this.controller,
    this.physics,
  });

  final String title;

  /// Small inline mark shown right after the large title, e.g. the AI sparkle.
  final Widget? titleSuffix;
  final String? subtitle;

  /// Optional second subtitle line (13sp, wraps to two lines) used by the home
  /// tip.
  final String? subtitleSecondary;

  /// Trailing controls shown next to the large title and in the collapsed bar.
  final List<Widget> actions;

  /// Box children laid out in one scroll view, separated by the caller.
  final List<Widget> children;

  final Future<void> Function()? onRefresh;
  final bool horizontalPadding;
  final ScrollController? controller;
  final ScrollPhysics? physics;

  @override
  State<AppPageScaffold> createState() => _AppPageScaffoldState();
}

class _AppPageScaffoldState extends State<AppPageScaffold> {
  ScrollController? _fallbackController;

  /// Drives only the header overlay, so scrolling does not rebuild the whole
  /// page or its sliver list.
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0);

  ScrollController get _controller => widget.controller ?? _fallbackController!;

  @override
  void initState() {
    super.initState();
    _attach(widget.controller);
  }

  @override
  void didUpdateWidget(covariant AppPageScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _detach(oldWidget.controller);
      _attach(widget.controller);
    }
  }

  void _attach(ScrollController? controller) {
    if (controller == null) {
      _fallbackController = ScrollController();
    }
    _controller.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _onScroll();
    });
  }

  void _detach(ScrollController? controller) {
    final active = controller ?? _fallbackController;
    active?.removeListener(_onScroll);
    if (controller == null) {
      _fallbackController?.dispose();
      _fallbackController = null;
    }
  }

  void _onScroll() {
    final value = _controller.hasClients
        ? _controller.offset.clamp(0.0, double.infinity)
        : 0.0;
    if (value != _scrollOffset.value) {
      _scrollOffset.value = value;
    }
  }

  @override
  void dispose() {
    _detach(widget.controller);
    _scrollOffset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final t = context.tokens;
    final horizontal = widget.horizontalPadding ? t.space.page : 0.0;
    final statusTop = media.padding.top;
    // The shell uses `extendBody: true`, so MediaQuery already reserves the
    // full floating navigation height (capsule + gap + safe area) as bottom
    // padding. Adding the navigation metrics again here would leave a large
    // dead zone under the last card.
    final bottomInset = media.padding.bottom + AppMetrics.pageBottomGap;

    // The large title is 40sp and collapses to a 20sp left-aligned bar title.
    // Both styles come from the theme so typography follows the design tokens.
    final expandedTitleStyle = t.text.pageTitle.copyWith(
      fontSize: AppFontSizes.s40,
    );
    final collapsedTitleStyle = t.text.barTitle.copyWith(
      fontSize: AppFontSizes.s20,
    );

    final hasActions = widget.actions.isNotEmpty;
    final contentWidth = media.size.width - horizontal * 2;
    final titleWidth = math.max(
      0.0,
      contentWidth -
          (hasActions ? AppMetrics.headerActionSlotWidth + t.space.sm : 0.0),
    );
    final suffixWidth = widget.titleSuffix == null
        ? 0.0
        : AppFontSizes.s14 + t.space.sm;
    final titleTextWidth = math.max(1.0, titleWidth - suffixWidth);

    // Measure with the same styles, width and text scaler as the rendered
    // title. This keeps the initial content position stable and lets the
    // header position itself without a two-pass layout.
    final expandedTitleHeight = _measureText(
      context,
      widget.title,
      expandedTitleStyle,
      titleTextWidth,
      maxLines: 2,
    );
    final collapsedTitleHeight = _measureText(
      context,
      widget.title,
      collapsedTitleStyle,
      titleTextWidth,
      maxLines: 1,
    );
    final subtitleHeight = widget.subtitle == null
        ? 0.0
        : _measureText(
            context,
            widget.subtitle!,
            t.text.caption,
            titleWidth,
            maxLines: 1,
          );
    final secondarySubtitleHeight = widget.subtitleSecondary == null
        ? 0.0
        : _measureText(
            context,
            widget.subtitleSecondary!,
            t.text.caption.copyWith(fontSize: AppFontSizes.s13),
            titleWidth,
            maxLines: 2,
          );

    final titleBlockHeight =
        expandedTitleHeight +
        (widget.subtitle == null ? 0.0 : t.space.xxs + subtitleHeight) +
        (widget.subtitleSecondary == null
            ? 0.0
            : t.space.xxxs + secondarySubtitleHeight);

    final expandedTitleTop = statusTop + AppMetrics.largeTitleTopInset;
    final contentTopInset = expandedTitleTop + titleBlockHeight + t.space.xl;
    final collapseDistance = math.max(
      1.0,
      contentTopInset - (statusTop + AppMetrics.collapsedBarHeight),
    );
    final collapsedTitleTop =
        statusTop + (AppMetrics.collapsedBarHeight - collapsedTitleHeight) / 2;
    // Expanded, the blur sits below the status bar with the same gap above the
    // title block (status bar to text) and below it (text to blur bottom), so
    // the text is vertically centred in the blur. As the header collapses, the
    // blur shrinks back to the collapsed bar so it stops just below the compact
    // title instead of covering half the page.
    final textGapAbove = expandedTitleTop - statusTop;
    final collapsedHeaderHeight =
        statusTop + AppMetrics.collapsedBarHeight + AppMetrics.headerBlurFade;
    final expandedHeaderHeight = math.max(
      expandedTitleTop + titleBlockHeight + textGapAbove,
      collapsedHeaderHeight,
    );
    double headerHeightFor(double scrollOffset) {
      final progress = (scrollOffset / collapseDistance).clamp(0.0, 1.0);
      return lerpDouble(expandedHeaderHeight, collapsedHeaderHeight, progress)!;
    }

    Widget scrollView = CustomScrollView(
      controller: _controller,
      physics: widget.physics ?? AppMotion.scrollPhysics(context),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            contentTopInset,
            horizontal,
            bottomInset,
          ),
          sliver: SliverList(
            delegate: SliverChildListDelegate(
              widget.children,
              addRepaintBoundaries: true,
            ),
          ),
        ),
      ],
    );

    final onRefresh = widget.onRefresh;
    Widget page = Stack(
      children: [
        Positioned.fill(
          child: ValueListenableBuilder<double>(
            valueListenable: _scrollOffset,
            builder: (context, scrollOffset, _) {
              final headerHeight = headerHeightFor(scrollOffset);
              return ValueListenableBuilder<bool>(
                valueListenable: reduceGlassNotifier,
                builder: (context, blurDisabled, child) {
                  if (blurDisabled || AppMetrics.headerBlurSigma <= 0) {
                    return child!;
                  }
                  return RepaintBoundary(
                    child: SoftEdgeBlur(
                      key: const Key('header-soft-edge-blur'),
                      edges: [
                        EdgeBlur(
                          type: EdgeType.topEdge,
                          size: headerHeight,
                          sigma: AppMetrics.headerBlurSigma,
                          controlPoints: [
                            ControlPoint(
                              position: 0,
                              type: ControlPointType.visible,
                            ),
                            ControlPoint(
                              position: AppMetrics.headerBlurFadeStart,
                              type: ControlPointType.visible,
                            ),
                            ControlPoint(
                              position: 1,
                              type: ControlPointType.transparent,
                            ),
                          ],
                        ),
                      ],
                      child: child!,
                    ),
                  );
                },
                child: scrollView,
              );
            },
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: ValueListenableBuilder<double>(
              valueListenable: _scrollOffset,
              builder: (context, scrollOffset, _) {
                final headerHeight = headerHeightFor(scrollOffset);
                return SizedBox(
                  height: headerHeight,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: reduceGlassNotifier,
                    builder: (context, blurDisabled, _) {
                      final blur =
                          !blurDisabled && AppMetrics.headerBlurSigma > 0;
                      final scrim = LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          for (final opacity
                              in blur
                                  ? AppMetrics.headerScrimOpacities
                                  : AppMetrics.headerScrimFallbackOpacities)
                            t.background.withValues(alpha: opacity),
                        ],
                        stops: AppMetrics.headerScrimStops,
                      );
                      return DecoratedBox(
                        key: const Key('header-blur-scrim'),
                        decoration: BoxDecoration(gradient: scrim),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ),
        _PageHeader(
          title: widget.title,
          titleSuffix: widget.titleSuffix,
          subtitle: widget.subtitle,
          subtitleSecondary: widget.subtitleSecondary,
          actions: widget.actions,
          offset: _scrollOffset,
          collapseDistance: collapseDistance,
          statusTop: statusTop,
          expandedTitleTop: expandedTitleTop,
          collapsedTitleTop: collapsedTitleTop,
          titleBlockHeight: titleBlockHeight,
          expandedTitleStyle: expandedTitleStyle,
          collapsedTitleStyle: collapsedTitleStyle,
          titleWidth: titleWidth,
          horizontal: horizontal,
        ),
      ],
    );

    // The refresh indicator sits outside the blur, scrim and title layers so
    // its spinner is painted on top of the header while pulling to refresh.
    if (onRefresh != null) {
      page = RefreshIndicator(
        color: t.accentStrong,
        backgroundColor: t.card,
        edgeOffset: statusTop + t.space.sm,
        onRefresh: onRefresh,
        child: page,
      );
    }
    return page;
  }

  static double _measureText(
    BuildContext context,
    String text,
    TextStyle style,
    double maxWidth, {
    required int maxLines,
  }) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: maxLines,
      ellipsis: '…',
    )..layout(maxWidth: math.max(1.0, maxWidth));
    return painter.height;
  }
}

/// Single title/action layer painted above the progressive blur.
class _PageHeader extends StatelessWidget {
  const _PageHeader({
    required this.title,
    required this.titleSuffix,
    required this.subtitle,
    required this.subtitleSecondary,
    required this.actions,
    required this.offset,
    required this.collapseDistance,
    required this.statusTop,
    required this.expandedTitleTop,
    required this.collapsedTitleTop,
    required this.titleBlockHeight,
    required this.expandedTitleStyle,
    required this.collapsedTitleStyle,
    required this.titleWidth,
    required this.horizontal,
  });

  final String title;
  final Widget? titleSuffix;
  final String? subtitle;
  final String? subtitleSecondary;
  final List<Widget> actions;
  final ValueNotifier<double> offset;
  final double collapseDistance;
  final double statusTop;
  final double expandedTitleTop;
  final double collapsedTitleTop;
  final double titleBlockHeight;
  final TextStyle expandedTitleStyle;
  final TextStyle collapsedTitleStyle;
  final double titleWidth;
  final double horizontal;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ValueListenableBuilder<double>(
      valueListenable: offset,
      builder: (context, scrollOffset, _) {
        final progress = (scrollOffset / collapseDistance).clamp(0.0, 1.0);
        final subtitleOpacity = (1 - progress * 2).clamp(0.0, 1.0);
        final titleTop = lerpDouble(
          expandedTitleTop,
          collapsedTitleTop,
          progress,
        )!;
        // The actions ride from the bottom-right of the expanded title block
        // to the vertical centre of the collapsed bar.
        final actionBoxTop = lerpDouble(
          expandedTitleTop + titleBlockHeight - AppMetrics.collapsedBarHeight,
          statusTop,
          progress,
        )!;
        final actionAlignment = Alignment(1, lerpDouble(1, 0, progress)!);

        return Stack(
          children: [
            Positioned(
              left: horizontal,
              top: titleTop,
              width: titleWidth,
              child: IgnorePointer(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            key: const Key('page-large-title'),
                            maxLines: progress >= 1 ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle.lerp(
                              expandedTitleStyle,
                              collapsedTitleStyle,
                              progress,
                            ),
                          ),
                        ),
                        if (titleSuffix != null) ...[
                          SizedBox(width: t.space.sm),
                          Padding(
                            padding: EdgeInsets.only(
                              bottom: t.space.xs * (1 - progress),
                            ),
                            child: titleSuffix!,
                          ),
                        ],
                      ],
                    ),
                    if (subtitle != null && progress < 0.5) ...[
                      SizedBox(height: t.space.xxs),
                      Opacity(
                        opacity: subtitleOpacity,
                        child: Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.text.caption,
                        ),
                      ),
                    ],
                    if (subtitleSecondary != null && progress < 0.5) ...[
                      SizedBox(height: t.space.xxxs),
                      Opacity(
                        opacity: subtitleOpacity,
                        child: Text(
                          subtitleSecondary!,
                          key: const Key('page-secondary-subtitle'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.text.caption.copyWith(
                            fontSize: AppFontSizes.s13,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (actions.isNotEmpty)
              Positioned(
                left: 0,
                right: horizontal,
                top: actionBoxTop,
                child: SizedBox(
                  height: AppMetrics.collapsedBarHeight,
                  child: Align(
                    alignment: actionAlignment,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final action in actions)
                          Padding(
                            padding: EdgeInsets.only(left: t.space.xxs),
                            child: action,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
