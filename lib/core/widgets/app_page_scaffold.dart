import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_motion.dart';
import '../theme/app_tokens.dart';

/// Root-tab page frame with an iOS-style large title.
///
/// The title sits 56dp below the status bar and scrolls away with the content.
/// Once the page has scrolled past [_collapseOffset] a small centred title fades
/// in on an 80% page-coloured blur strip, so long pages keep their context
/// without ever bleeding content into the status bar.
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
  static const double _collapseOffset = 40;

  ScrollController? _fallbackController;
  ScrollController get _controller => widget.controller ?? _fallbackController!;
  bool _collapsed = false;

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
    final collapsed = _controller.hasClients
        ? _controller.offset > _collapseOffset
        : false;
    if (collapsed != _collapsed) {
      setState(() => _collapsed = collapsed);
    }
  }

  @override
  void dispose() {
    _detach(widget.controller);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final t = context.tokens;
    final horizontal = widget.horizontalPadding ? t.space.page : 0.0;
    final topInset = media.padding.top + AppMetrics.largeTitleTopInset;
    // The shell uses `extendBody: true`, so MediaQuery already reserves the
    // full floating navigation height (capsule + gap + safe area) as bottom
    // padding. Adding the navigation metrics again here would leave a large
    // dead zone under the last card.
    final bottomInset = media.padding.bottom + AppMetrics.pageBottomGap;

    final content = <Widget>[
      _LargeTitle(
        title: widget.title,
        titleSuffix: widget.titleSuffix,
        subtitle: widget.subtitle,
        subtitleSecondary: widget.subtitleSecondary,
        actions: widget.actions,
      ),
      SizedBox(height: t.space.xl),
      ...widget.children,
    ];

    Widget scrollView = CustomScrollView(
      controller: _controller,
      physics: widget.physics ?? AppMotion.scrollPhysics(context),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            topInset,
            horizontal,
            bottomInset,
          ),
          sliver: SliverList(delegate: SliverChildListDelegate(content)),
        ),
      ],
    );

    final onRefresh = widget.onRefresh;
    if (onRefresh != null) {
      scrollView = RefreshIndicator(
        color: t.accentStrong,
        backgroundColor: t.card,
        edgeOffset: media.padding.top + t.space.sm,
        onRefresh: onRefresh,
        child: scrollView,
      );
    }

    return Stack(
      children: [
        Positioned.fill(child: scrollView),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _CollapsedTitleBar(
            title: widget.title,
            actions: widget.actions,
            visible: _collapsed,
            topInset: media.padding.top,
          ),
        ),
      ],
    );
  }
}

class _LargeTitle extends StatelessWidget {
  const _LargeTitle({
    required this.title,
    required this.titleSuffix,
    required this.subtitle,
    required this.subtitleSecondary,
    required this.actions,
  });

  final String title;
  final Widget? titleSuffix;
  final String? subtitle;
  final String? subtitleSecondary;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        key: const Key('page-large-title'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.text.pageTitle,
                      ),
                    ),
                    if (titleSuffix != null) ...[
                      SizedBox(width: t.space.sm),
                      Padding(
                        padding: EdgeInsets.only(bottom: t.space.xs),
                        child: titleSuffix,
                      ),
                    ],
                  ],
                ),
              ),
              if (subtitle != null) ...[
                SizedBox(height: t.space.xxs),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.caption,
                ),
              ],
              if (subtitleSecondary != null) ...[
                SizedBox(height: t.space.xxxs),
                Text(
                  subtitleSecondary!,
                  key: const Key('page-secondary-subtitle'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.caption.copyWith(fontSize: AppFontSizes.s13),
                ),
              ],
            ],
          ),
        ),
        if (actions.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(left: t.space.sm),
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
      ],
    );
  }
}

class _CollapsedTitleBar extends StatelessWidget {
  const _CollapsedTitleBar({
    required this.title,
    required this.actions,
    required this.visible,
    required this.topInset,
  });

  final String title;
  final List<Widget> actions;
  final bool visible;
  final double topInset;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final reduce = AppMotion.reduce(context);
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        key: const Key('page-collapsed-bar'),
        opacity: visible ? 1 : 0,
        duration: AppMotion.duration(context, AppMotion.chip),
        curve: AppMotion.easeOut,
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: reduce ? 0 : 20,
              sigmaY: reduce ? 0 : 20,
            ),
            child: Container(
              height: topInset + AppMetrics.collapsedBarHeight,
              padding: EdgeInsets.only(top: topInset),
              decoration: BoxDecoration(
                color: t.background.withValues(alpha: 0.80),
              ),
              child: Stack(
                children: [
                  Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: actions.isEmpty
                            ? t.space.lg
                            : t.space.page + t.space.xxl + t.space.sm,
                      ),
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.text.barTitle,
                      ),
                    ),
                  ),
                  if (actions.isNotEmpty)
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: t.space.sm,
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
