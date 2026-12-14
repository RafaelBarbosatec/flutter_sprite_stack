import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_theme.dart';

typedef CarouselItemBuilder = Widget Function(
  BuildContext context,
  int index,
  bool focused,
);

/// Horizontal carousel: the centred card is the big one, the neighbours are
/// smaller and fully visible — on wide screens both sides sit beside the
/// centre, on phones they peek in from the edges without being cut.
///
/// Unlike a plain [PageView] it takes mouse drags (so it works on the web),
/// and a tap on a side card brings it to the centre instead of pressing
/// whatever button it carries — side cards are wrapped in an [IgnorePointer]
/// for that reason.
class PageCarousel extends StatefulWidget {
  const PageCarousel({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.initialPage = 0,
    this.onPageChanged,
    this.maxCardWidth = 520,
    this.sideScale = 0.84,
    this.showDots = true,
  });

  final int itemCount;

  /// Builds one card. [focused] is true for the card nearest the centre, so
  /// the caller can draw the selected state on it.
  final CarouselItemBuilder itemBuilder;

  final int initialPage;
  final ValueChanged<int>? onPageChanged;

  /// Cap for the centre card width; the sides are [sideScale] of it.
  final double maxCardWidth;

  /// Size of a fully off-centre card relative to the centre one.
  final double sideScale;

  final bool showDots;

  @override
  State<PageCarousel> createState() => _PageCarouselState();
}

class _PageCarouselState extends State<PageCarousel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );

  late int _index = widget.initialPage;

  /// Continuous page position: 0.0 is the first card, 1.5 sits between the
  /// second and the third. Drags move it; the animation settles it.
  late double _position = widget.initialPage.toDouble();

  double _from = 0;
  double _to = 0;

  /// Distance in pixels between two adjacent card centres, set on build.
  double _slot = 1;

  @override
  void initState() {
    super.initState();
    _animation.addListener(() {
      final t = Curves.easeOutCubic.transform(_animation.value);
      setState(() => _position = _from + (_to - _from) * t);
    });
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  void _settle(double target) {
    final clamped = target.clamp(0.0, (widget.itemCount - 1).toDouble());
    _from = _position;
    _to = clamped;
    _animation.forward(from: 0);

    final index = clamped.round();
    if (index != _index) {
      _index = index;
      widget.onPageChanged?.call(index);
    }
  }

  void _onDragStart(DragStartDetails details) {
    _animation.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final delta = details.primaryDelta ?? 0;
    setState(() {
      _position = (_position - delta / _slot).clamp(
        -0.3,
        widget.itemCount - 0.7,
      );
    });
  }

  void _onDragEnd(DragEndDetails details) {
    // A flick advances one page even when the finger barely moved.
    final velocity = details.primaryVelocity ?? 0;
    final boost = velocity / (_slot * 4);
    _settle((_position - boost).roundToDouble());
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final height = constraints.maxHeight;

              final double cardWidth;
              final double slot;

              // Three cards fit side by side — centre plus two full
              // neighbours — only when the centre would still be wide enough
              // to read. On phones it is not: use the peek layout instead.
              final roomy = (width / 2 - 16 - 12) / (0.5 + widget.sideScale);
              final threeUp = roomy >= 400;

              if (threeUp) {
                cardWidth = math.min(roomy, widget.maxCardWidth);
                slot = cardWidth / 2 + cardWidth * widget.sideScale / 2 + 16;
              } else {
                cardWidth = math.min(width * 0.78, widget.maxCardWidth);
                final side = cardWidth * widget.sideScale;
                // Outer edge of the neighbour lands 12 px inside the viewport:
                // the card ends on screen instead of being sliced by the edge.
                slot = math.min(
                  width / 2 - 12 - side / 2,
                  cardWidth * 0.95,
                );
              }
              _slot = math.max(slot, 1);

              final visible = <(int, double)>[];
              for (var i = 0; i < widget.itemCount; i++) {
                final r = i - _position;
                if (r.abs() > 1.6) continue;
                visible.add((i, r));
              }
              // Paint the farthest cards first so the centre one is on top.
              visible.sort((a, b) => b.$2.abs().compareTo(a.$2.abs()));

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: _onDragStart,
                onHorizontalDragUpdate: _onDragUpdate,
                onHorizontalDragEnd: _onDragEnd,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (final (index, r) in visible)
                      _card(
                        context,
                        index,
                        r,
                        width: width,
                        height: height,
                        cardWidth: cardWidth,
                        slot: _slot,
                      ),
                  ],
                ),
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
                    onTap: () => _settle(i.toDouble()),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 8,
                      ),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: i == _index ? 18 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color:
                              i == _index ? RaceColors.accent : Colors.white24,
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

  Widget _card(
    BuildContext context,
    int index,
    double r, {
    required double width,
    required double height,
    required double cardWidth,
    required double slot,
  }) {
    final distance = r.abs().clamp(0.0, 1.0);
    final scale =
        1 - (1 - widget.sideScale) * Curves.easeOut.transform(distance);
    final focused = distance < 0.5;

    Widget card = widget.itemBuilder(context, index, focused);
    if (!focused) {
      // Focus, don't press: a tap on a side card brings it to the centre.
      card = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _settle(index.toDouble()),
        child: IgnorePointer(child: card),
      );
    }

    return Positioned(
      left: width / 2 - cardWidth / 2 + r * slot,
      top: 0,
      width: cardWidth,
      height: height,
      child: Transform.scale(scale: scale, child: card),
    );
  }
}
