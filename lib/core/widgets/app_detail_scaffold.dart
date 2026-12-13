import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_motion.dart';
import '../theme/app_tokens.dart';
import '../theme/glass.dart';
import 'app_card.dart';

/// Frame for pushed detail pages.
///
/// The page starts with a plain back chevron and a left-aligned 28sp title,
/// matching the root tabs. Once the body scrolls past the title, the title
/// collapses into the same centred 44dp blur bar used by root pages, with the
/// back button staying available on the left.
///
/// The body is one scroll view with the shared page padding; an optional
/// [bottomBar] pins the primary action above the gesture inset and reserves
/// its height so content is never hidden behind it.
///
/// Pass [slivers] instead of [children] when the body needs lazy rendering
/// (for example a long result list). Slivers receive the shared horizontal
/// padding from this scaffold and are responsible for their own vertical
/// spacing; the bottom page inset is appended automatically.
class AppDetailScaffold extends StatefulWidget {
  const AppDetailScaffold({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.children = const [],
    this.slivers,
    this.bottomBar,
    this.onRefresh,
    this.onBack,
    this.horizontalPadding = true,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final List<Widget> children;
  final List<Widget>? slivers;
  final Widget? bottomBar;
  final Future<void> Function()? onRefresh;
  final VoidCallback? onBack;
  final bool horizontalPadding;

  @override
  State<AppDetailScaffold> createState() => _AppDetailScaffoldState();
}

class _AppDetailScaffoldState extends State<AppDetailScaffold> {
  static const double _collapseOffset = 40;

  final ScrollController _controller = ScrollController();
  bool _collapsed = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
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
  Widget build(BuildContext context) {
    final t = context.tokens;
    final media = MediaQuery.of(context);
    final horizontal = widget.horizontalPadding ? t.space.page : 0.0;
    final topInset = media.padding.top + AppMetrics.detailBarHeight;
    final bottomGap =
        AppMetrics.pageBottomGap +
        (widget.bottomBar == null ? media.padding.bottom : 0);

    final bodySlivers = widget.slivers;
    final List<Widget> scrollSlivers = [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          horizontal,
          topInset + t.space.xs,
          horizontal,
          0,
        ),
        sliver: SliverToBoxAdapter(
          child: _LargeTitle(title: widget.title, subtitle: widget.subtitle),
        ),
      ),
      SliverToBoxAdapter(child: SizedBox(height: t.space.xl)),
      if (bodySlivers != null)
        for (final sliver in bodySlivers)
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: horizontal),
            sliver: sliver,
          )
      else
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: horizontal),
          sliver: SliverList(
            delegate: SliverChildListDelegate(widget.children),
          ),
        ),
      SliverToBoxAdapter(child: SizedBox(height: bottomGap)),
    ];

    Widget scrollView = CustomScrollView(
      controller: _controller,
      physics: AppMotion.scrollPhysics(context),
      slivers: scrollSlivers,
    );

    final refresh = widget.onRefresh;
    if (refresh != null) {
      scrollView = RefreshIndicator(
        color: t.accentStrong,
        backgroundColor: t.card,
        edgeOffset: media.padding.top + t.space.sm,
        onRefresh: refresh,
        child: scrollView,
      );
    }

    final actionBar = widget.bottomBar;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: scrollView),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: _DetailTopBar(
                      title: widget.title,
                      actions: widget.actions,
                      visible: _collapsed,
                      topInset: media.padding.top,
                      onBack:
                          widget.onBack ??
                          () => Navigator.of(context).maybePop(),
                    ),
                  ),
                ],
              ),
            ),
            if (actionBar != null)
              SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontal,
                    t.space.sm,
                    horizontal,
                    t.space.lg,
                  ),
                  child: actionBar,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LargeTitle extends StatelessWidget {
  const _LargeTitle({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            key: const Key('detail-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.text.detailTitle,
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
      ],
    );
  }
}

class _DetailTopBar extends StatelessWidget {
  const _DetailTopBar({
    required this.title,
    required this.actions,
    required this.visible,
    required this.topInset,
    required this.onBack,
  });

  final String title;
  final List<Widget> actions;
  final bool visible;
  final double topInset;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final reduce = AppMotion.reduce(context);
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: visible && !reduce ? 20 : 0,
          sigmaY: visible && !reduce ? 20 : 0,
        ),
        child: AnimatedContainer(
          duration: AppMotion.duration(context, AppMotion.chip),
          curve: AppMotion.easeOut,
          height: topInset + AppMetrics.detailBarHeight,
          padding: EdgeInsets.only(top: topInset),
          decoration: BoxDecoration(
            color: visible ? t.background.withValues(alpha: 0.80) : null,
          ),
          child: Stack(
            children: [
              Positioned(
                left: t.space.xxs,
                top: 0,
                bottom: 0,
                child: Center(
                  child: Semantics(
                    button: true,
                    label: '返回',
                    excludeSemantics: true,
                    child: PressableScale(
                      onTap: onBack,
                      child: SizedBox(
                        width: AppMetrics.detailBackSize,
                        height: AppMetrics.detailBackSize,
                        child: Icon(
                          Icons.arrow_back_rounded,
                          size: 21,
                          color: t.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              AnimatedSwitcher(
                duration: AppMotion.duration(context, AppMotion.chip),
                switchInCurve: AppMotion.easeOut,
                switchOutCurve: AppMotion.easeOut,
                child: visible
                    ? Center(
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: actions.isEmpty
                                ? t.space.xxl + t.space.lg
                                : t.space.page + t.space.xxl + t.space.sm,
                          ),
                          child: Text(
                            title,
                            key: const Key('detail-collapsed-title'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: t.text.barTitle,
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              if (actions.isNotEmpty)
                Positioned(
                  right: t.space.xxs,
                  top: 0,
                  bottom: 0,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final action in actions)
                        Padding(
                          padding: EdgeInsets.only(left: t.space.xxs),
                          child: Center(child: action),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
