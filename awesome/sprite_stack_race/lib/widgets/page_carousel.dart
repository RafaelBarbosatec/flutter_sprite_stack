import 'package:flutter/material.dart';

import '../app_theme.dart';

/// Horizontal page carousel: the page in the middle is the big one, the
/// neighbours peek in from the sides, smaller.
///
/// The focus follows the swipe — the caller only has to listen to
/// [onPageChanged] (or read its own index) and the card in the centre is the
/// selected one. Side cards are wrapped in an [IgnorePointer] with a tap
/// handler that animates them into focus, so their buttons cannot be pressed
/// until they are actually the current page.
class PageCarousel extends StatefulWidget {
  const PageCarousel({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.initialPage = 0,
    this.onPageChanged,
    this.viewportFraction = 0.82,
    this.minScale = 0.86,
    this.showDots = true,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final int initialPage;
  final ValueChanged<int>? onPageChanged;

  /// Width of one page, as a fraction of the viewport. Below 1 so the
  /// neighbours are partially visible.
  final double viewportFraction;

  /// Scale of a fully-off-centre page. `1` is the centre page.
  final double minScale;

  final bool showDots;

  @override
  State<PageCarousel> createState() => _PageCarouselState();
}

class _PageCarouselState extends State<PageCarousel> {
  late final PageController _controller = PageController(
    initialPage: widget.initialPage,
    viewportFraction: widget.viewportFraction,
  );
  late int _page = widget.initialPage;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    if (index == _page) return;
    _controller.animateToPage(
      index,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final page =
                  _controller.hasClients && _controller.position.haveDimensions
                      ? (_controller.page ?? _page.toDouble())
                      : _page.toDouble();

              return PageView.builder(
                controller: _controller,
                itemCount: widget.itemCount,
                onPageChanged: (index) {
                  setState(() => _page = index);
                  widget.onPageChanged?.call(index);
                },
                itemBuilder: (context, index) {
                  final distance = (page - index).abs().clamp(0.0, 1.0);
                  final scale = 1 -
                      (1 - widget.minScale) *
                          Curves.easeOut.transform(distance);

                  Widget child = widget.itemBuilder(context, index);
                  if (index != _page) {
                    // Focus, don't press: a tap on a side card brings it to the
                    // centre instead of hitting whatever button it carries.
                    child = GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _goTo(index),
                      child: IgnorePointer(child: child),
                    );
                  }

                  return Transform.scale(
                    scale: scale,
                    child: child,
                  );
                },
              );
            },
          ),
        ),
        if (widget.showDots && widget.itemCount > 1)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < widget.itemCount; i++)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _goTo(i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 8,
                      ),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: i == _page ? 18 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color:
                              i == _page ? RaceColors.accent : Colors.white24,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
