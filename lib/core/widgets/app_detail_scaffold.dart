import 'package:flutter/material.dart';

import '../theme/app_motion.dart';
import '../theme/app_tokens.dart';
import '../theme/glass.dart';
import 'app_card.dart';

/// Frame for pushed detail pages.
///
/// Detail pages use a compact 52dp top bar with a plain back chevron and a
/// centred title instead of the large collapsing title used by root tabs. The
/// body is one scroll view with the shared page padding; an optional
/// [bottomBar] pins the primary action above the gesture inset.
///
/// Pass [slivers] instead of [children] when the body needs lazy rendering
/// (for example a long result list). Slivers receive the shared horizontal
/// padding from this scaffold and are responsible for their own vertical
/// spacing; the bottom page inset is appended automatically.
class AppDetailScaffold extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final t = context.tokens;
    final media = MediaQuery.of(context);
    final horizontal = horizontalPadding ? t.space.page : 0.0;

    final bodySlivers = slivers;
    final List<Widget> scrollSlivers;
    if (bodySlivers != null) {
      scrollSlivers = [
        for (var i = 0; i < bodySlivers.length; i++)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontal,
              i == 0 ? t.space.sm : 0,
              horizontal,
              0,
            ),
            sliver: bodySlivers[i],
          ),
        SliverToBoxAdapter(
          child: SizedBox(
            height: AppMetrics.pageBottomGap + media.padding.bottom,
          ),
        ),
      ];
    } else {
      scrollSlivers = [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            t.space.sm,
            horizontal,
            AppMetrics.pageBottomGap + media.padding.bottom,
          ),
          sliver: SliverList(delegate: SliverChildListDelegate(children)),
        ),
      ];
    }

    Widget scrollView = CustomScrollView(
      physics: AppMotion.scrollPhysics(context),
      slivers: scrollSlivers,
    );

    final refresh = onRefresh;
    if (refresh != null) {
      scrollView = RefreshIndicator(
        color: t.accentStrong,
        backgroundColor: t.card,
        edgeOffset: media.padding.top + t.space.sm,
        onRefresh: refresh,
        child: scrollView,
      );
    }

    final actionBar = bottomBar;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _DetailBar(
                title: title,
                subtitle: subtitle,
                actions: actions,
                onBack: onBack ?? () => Navigator.of(context).maybePop(),
              ),
              Expanded(child: scrollView),
              if (actionBar != null)
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      horizontal,
                      t.space.sm,
                      horizontal,
                      t.space.xxl,
                    ),
                    child: actionBar,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailBar extends StatelessWidget {
  const _DetailBar({
    required this.title,
    required this.subtitle,
    required this.actions,
    required this.onBack,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasActions = actions.isNotEmpty;
    return SizedBox(
      height: AppMetrics.detailBarHeight,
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
          Center(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: hasActions ? t.space.xxl + t.space.lg : t.space.xxl,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      key: const Key('detail-title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: t.text.barTitle,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: t.text.caption,
                    ),
                ],
              ),
            ),
          ),
          if (hasActions)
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
    );
  }
}
