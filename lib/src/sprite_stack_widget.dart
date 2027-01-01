import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter/scheduler.dart';

import 'slice_cut.dart';
import 'sprite_stack.dart';
import 'sprite_stack_motion.dart';
import 'sprite_stack_painter.dart';

/// A [SpriteStack] as a self-contained widget: centred in its box and able to
/// spin on its own.
///
/// [SpriteStackPainter] anchors the stack at the **bottom** of the canvas,
/// because that is the point the renderer needs for ground props. Dropped into
/// a plain `CustomPaint`, a prop therefore sits at the bottom edge — and once
/// the slices overlap it also looks off-centre vertically, by up to ~12% of its
/// height. This widget measures the rendered silhouette (not the slice box)
/// once per stack and lifts the drawing so the body lands in the middle of the
/// box, whatever the box size.
///
/// The stack is **not** owned by the widget: the caller loads it and disposes
/// it, so the same stack can be shared by several widgets.
///
/// ```dart
/// final stack = await SpriteStack.load('sprites/car/slices.png', sliceCount: 15);
/// // ...
/// SizedBox(
///   width: 220,
///   height: 220,
///   child: SpriteStackWidget(stack: stack, scale: 3, spin: 0.6),
/// );
/// ```
class SpriteStackWidget extends StatefulWidget {
  const SpriteStackWidget({
    super.key,
    required this.stack,
    this.scale = 1,
    this.pitch = SpriteStack.defaultPitch,
    this.spacing = 1,
    this.yaw = 0,
    this.spin = 0,
    this.roll = 0,
    this.rollPivot = 0,
    this.frame = 0,
    this.motion,
    this.time = 0,
    this.cut,
    this.outline = true,
    this.shadow = SpriteStackShadowMode.cast,
    this.pixelSnap = true,
    this.outlineColor = const Color(0xFF181C24),
    this.shadowColor = const Color(0x55000000),
    this.shadowOffset = const Offset(2, 3),
    this.stackPaint,
    this.sliceStep = 1,
    this.center = true,
    this.offset = Offset.zero,
    this.size,
  });

  /// The stack to draw. The caller keeps ownership (and must dispose it).
  final SpriteStack stack;

  /// Display scale in logical pixels per art pixel.
  final double scale;

  /// Camera tilt, `0` (edge-on) to `pi / 2` (top-down).
  final double pitch;

  /// Lift between slices, in source pixels.
  final double spacing;

  /// Rotation around the vertical axis, in radians.
  final double yaw;

  /// Angular speed in radians per second. `0` keeps the stack still, and
  /// negative values spin the other way.
  final double spin;

  /// Screen-space tilt of the finished sprite, in radians.
  final double roll;

  /// Pivot of [roll] as a fraction of the body height above the anchor.
  final double rollPivot;

  /// Atlas frame to draw.
  final int frame;

  /// Optional per-slice deformation (sway, lean).
  final StackMotion? motion;

  /// Clock for [motion], in seconds.
  final double time;

  /// Optional slice cutaway (hide the roof of a house, open a crate).
  final SliceCut? cut;

  /// Whether to draw the crisp 1 px outer outline.
  final bool outline;

  /// What to draw of the prop and its projected ground shadow.
  final SpriteStackShadowMode shadow;

  /// Rounds the ground anchor to whole pixels.
  final bool pixelSnap;

  /// Outline colour for the finished stack.
  final Color outlineColor;

  /// Ground shadow colour.
  final Color shadowColor;

  /// Where the ground shadow is thrown, in art pixels; see
  /// `SpriteStack.render`.
  final Offset shadowOffset;

  /// Optional paint, e.g. to apply a colour filter to the body.
  final Paint? stackPaint;

  /// Draws every `N`th cross-section; see [SpriteStack.render].
  final int sliceStep;

  /// Lifts the stack so its body sits in the middle of the box.
  ///
  /// Set to `false` to keep the renderer's natural anchor: the bottom centre of
  /// the ground slice, at the bottom of the box.
  final bool center;

  /// Extra offset applied after [center], in logical pixels.
  final Offset offset;

  /// Fixed box size. When `null` the widget fills the space its parent gives
  /// it, and falls back to the stack's own footprint when unconstrained.
  final Size? size;

  @override
  State<SpriteStackWidget> createState() => _SpriteStackWidgetState();
}

class _SpriteStackWidgetState extends State<SpriteStackWidget>
    with SingleTickerProviderStateMixin {
  /// Silhouette heights measured at scale 1, keyed by stack instance, so the
  /// same stack shown in three widgets is only measured once.
  static final Expando<double> _heights = Expando<double>('projectedHeight');

  static final _measuring = Expando<Future<double>>('pendingHeight');

  static final double _referenceSquash =
      SpriteStack.squashFor(SpriteStack.defaultPitch);

  /// Yaw accumulated from [SpriteStackWidget.spin].
  final ValueNotifier<double> _spun = ValueNotifier<double>(0);

  Ticker? _ticker;
  Duration _lastTick = Duration.zero;
  double? _bodyHeight;

  @override
  void initState() {
    super.initState();
    _measure();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant SpriteStackWidget oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.stack != widget.stack) {
      // A recoloured or reloaded stack is a new instance of the same body.
      // Keep the height measured for the previous one until the new one is
      // measured: dropping to the slice-box estimate in between lifts the
      // body by several pixels for a frame or two, which reads as a twitch
      // whenever a palette swap swaps in a new stack.
      _bodyHeight = _heights[widget.stack] ?? _bodyHeight;
      _measure();
    }
    if (oldWidget.spin != widget.spin) _syncTicker();
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _spun.dispose();
    super.dispose();
  }

  void _syncTicker() {
    if (widget.spin == 0) {
      _ticker?.stop();
      return;
    }
    if (_ticker?.isActive ?? false) return;

    _lastTick = Duration.zero;
    (_ticker ??= createTicker(_onTick)).start();
  }

  void _onTick(Duration elapsed) {
    final delta = (elapsed - _lastTick).inMicroseconds / 1000000;
    _lastTick = elapsed;
    if (delta <= 0) return;

    const turn = 2 * math.pi;
    var next = (_spun.value + widget.spin * delta) % turn;
    if (next < 0) next += turn;
    _spun.value = next;
  }

  Future<void> _measure() async {
    // Called from `initState`/`didUpdateWidget`, both before the next build, so
    // the cached value can be assigned directly.
    final cached = _heights[widget.stack];
    if (cached != null) {
      _bodyHeight = cached;
      return;
    }

    final stack = widget.stack;
    try {
      final height = await (_measuring[stack] ??= _measureOnce(stack));
      if (!mounted || stack != widget.stack) return;
      setState(() => _bodyHeight = height);
    } catch (_) {
      // Measuring is an optimisation: if `toImage` is unavailable (some web
      // setups), the slice-box estimate below still centres the stack closely.
    }
  }

  static Future<double> _measureOnce(SpriteStack stack) async {
    try {
      final height = await _measureBodyHeight(stack);
      _heights[stack] = height;
      return height;
    } finally {
      _measuring[stack] = null;
    }
  }

  /// Height of the stack's *visible pixels* at scale 1, lift excluded,
  /// averaged over six angles.
  ///
  /// [SpriteStack.heightFor] measures the slice box, but a strip has
  /// transparent padding and its projected slices overlap. Rendering the stack
  /// offscreen and reading the alpha row back gives the height that is actually
  /// drawn. Averaging over angles keeps a spinning stack from bobbing.
  static Future<double> _measureBodyHeight(SpriteStack stack) async {
    const steps = 6;
    final side = stack.sliceWidth + stack.sliceHeight + stack.sliceCount + 32;
    final anchor = Offset(side / 2, side - 16.0);
    final heights = <double>[];

    for (var i = 0; i < steps; i++) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      stack.render(
        canvas,
        position: anchor,
        yaw: i * math.pi / steps,
        scale: 1,
        shadow: SpriteStackShadowMode.none,
      );
      final picture = recorder.endRecording();
      final ui.Image image;
      try {
        image = await picture.toImage(side, side);
      } finally {
        picture.dispose();
      }
      final ByteData? data;
      try {
        data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      } finally {
        image.dispose();
      }
      if (data == null) continue;

      final bytes =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      var top = side;
      for (var y = 0; y < top; y++) {
        final row = y * side * 4 + 3;
        for (var x = 0; x < side; x++) {
          if (bytes[row + x * 4] != 0) {
            top = y;
            break;
          }
        }
      }
      if (top < side) heights.add(anchor.dy - top);
    }

    if (heights.isEmpty) {
      return math.max(1.0, stack.heightFor() - (stack.sliceCount - 1));
    }
    final average = heights.reduce((a, b) => a + b) / heights.length;
    // The renders above ran with spacing 1, so drop that lift.
    return math.max(1.0, average - (stack.sliceCount - 1));
  }

  /// Height of the drawn body, in logical pixels, including the slice lift.
  double get _paintedHeight {
    final stack = widget.stack;
    final lift = (stack.sliceCount - 1) * widget.spacing;
    final body = _bodyHeight;
    final art = body == null
        ? stack.heightFor(pitch: widget.pitch, spacing: widget.spacing)
        : lift + body * SpriteStack.squashFor(widget.pitch) / _referenceSquash;
    return art * widget.scale;
  }

  Size _resolveSize(BoxConstraints constraints) {
    final body = _paintedHeight;
    return widget.size ??
        Size(
          constraints.hasBoundedWidth
              ? constraints.maxWidth
              : widget.stack.sliceWidth * widget.scale,
          constraints.hasBoundedHeight ? constraints.maxHeight : body,
        );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = _resolveSize(constraints);
        final lift = widget.center
            ? Offset(widget.offset.dx, (_paintedHeight - size.height) / 2)
            : widget.offset;

        return RepaintBoundary(
          child: AnimatedBuilder(
            animation: _spun,
            builder: (context, _) => CustomPaint(
              size: size,
              painter: SpriteStackPainter(
                stack: widget.stack,
                yaw: widget.yaw + _spun.value,
                pitch: widget.pitch,
                roll: widget.roll,
                rollPivot: widget.rollPivot,
                scale: widget.scale,
                spacing: widget.spacing,
                offset: lift,
                frame: widget.frame,
                motion: widget.motion,
                time: widget.time,
                cut: widget.cut,
                pixelSnap: widget.pixelSnap,
                outline: widget.outline,
                shadow: widget.shadow,
                outlineColor: widget.outlineColor,
                shadowColor: widget.shadowColor,
                shadowOffset: widget.shadowOffset,
                stackPaint: widget.stackPaint,
                sliceStep: widget.sliceStep,
              ),
            ),
          ),
        );
      },
    );
  }
}
