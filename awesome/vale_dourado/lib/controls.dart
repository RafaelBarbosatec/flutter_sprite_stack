import 'package:material_ui/material_ui.dart';

import 'walk.dart';

class WalkPad extends StatefulWidget {
  const WalkPad({super.key, required this.walk, required this.changed});
  final Walk walk;
  final VoidCallback changed;
  @override
  State<WalkPad> createState() => _WalkPadState();
}

class _WalkPadState extends State<WalkPad> {
  int? pointer;
  void update(PointerEvent event) {
    if (event.pointer != pointer) return;
    final v = (event.localPosition - const Offset(62, 62)) / 42;
    widget.walk.stick = v.distance > 1 ? v / v.distance : v;
    widget.changed();
  }

  void release(PointerEvent event) {
    if (pointer != event.pointer) return;
    pointer = null;
    widget.walk.stick = Offset.zero;
    widget.changed();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Stack(
      children: [
        Positioned(
          left: 18,
          bottom: 18,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              pointer ??= e.pointer;
              update(e);
            },
            onPointerMove: update,
            onPointerUp: release,
            onPointerCancel: release,
            child: Container(
              width: 124,
              height: 124,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0x83282137),
                border: Border.all(color: const Color(0xbfffd38a), width: 2),
              ),
              child: Transform.translate(
                offset: widget.walk.stick * 39,
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0xedffedc7),
                  ),
                  child: SizedBox.square(
                    dimension: 42,
                    child: Icon(
                      Icons.open_with_rounded,
                      color: Color(0xff443047),
                      size: 24,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: 22,
          bottom: 30,
          child: Listener(
            onPointerDown: (_) {
              widget.walk.running = true;
              widget.changed();
            },
            onPointerUp: (_) {
              widget.walk.running = false;
              widget.changed();
            },
            onPointerCancel: (_) {
              widget.walk.running = false;
              widget.changed();
            },
            child: Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.walk.running
                    ? const Color(0xffcc5429)
                    : const Color(0xcd282137),
                border: Border.all(color: const Color(0xffffd38a), width: 2),
              ),
              child: const Icon(
                Icons.directions_run_rounded,
                size: 34,
                color: Color(0xffffedc7),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
