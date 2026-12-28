import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'slice_cut.dart';
import 'sprite_stack.dart';
import 'sprite_stack_bounds.dart';
import 'sprite_stack_motion.dart';

/// A [SpriteStack] rasterised once into a [ui.Image].
///
/// `BakedSpriteStack` records a `Picture`, which is a **display list**: every
/// replay re-executes the recorded ops, and the software rasterizer records one
/// `drawPoints` per palette colour. That is cheap for a single prop, but a row
/// of buildings multiplies both the colour groups and the vertex count every
/// frame.
///
/// An image is a texture: the same prop costs one `drawImageRect` no matter how
/// many slices or colours it has. Bake the frames once at load and the per-frame
/// cost of a prop becomes a single texture draw.
///
/// ```dart
/// final frame = await house.bakeImage(yaw: 0.6, scale: 4);
/// // Per frame:
/// frame.draw(canvas, groundPosition);
/// // ...
/// frame.dispose();
/// ```
///
/// The image is baked at exactly `scale`, so draw it at the same scale with
/// nearest-neighbour filtering — that is what [draw] does.
class BakedSpriteStackImage {
  BakedSpriteStackImage._(
    this.image,
    this.bounds,
    this.yaw, {
    required this.frame,
    required this.bleed,
  }) : _paint = ui.Paint()
          ..filterQuality = ui.FilterQuality.none
          ..isAntiAlias = false;

  /// The rasterised frame, including a transparent [bleed] margin.
  final ui.Image image;

  /// Projected bounds of the frame, in art pixels, without [bleed].
  final SpriteStackBounds bounds;

  /// Yaw this frame was baked at, in radians.
  final double yaw;

  /// Atlas frame this image was baked from.
  final int frame;

  /// Transparent margin baked around [bounds], in pixels.
  ///
  /// It absorbs the 1 px overhang `boundsFor` documents, the rounded per-slice
  /// lift and the shadow's sideways offset, so no ink is clipped.
  final double bleed;

  final ui.Paint _paint;

  bool _disposed = false;

  /// Whether [dispose] has been called.
  bool get isDisposed => _disposed;

  /// The rectangle [image] occupies when [draw] is called at [position].
  ///
  /// [position] is the same anchor point that was passed to `render`
  /// (`boundsFor`'s ground point by default, i.e. the ground contact point),
  /// not the top-left corner.
  ui.Rect destinationAt(ui.Offset position) => ui.Rect.fromLTWH(
        position.dx - bounds.ground.dx - bleed,
        position.dy - bounds.ground.dy - bleed,
        image.width.toDouble(),
        image.height.toDouble(),
      );

  /// Draws the baked texture with its anchor point at [position].
  ///
  /// This is one `drawImageRect`: no slices, no buffer, no per-colour points.
  void draw(ui.Canvas canvas, ui.Offset position) {
    assert(!_disposed, 'BakedSpriteStackImage used after dispose()');
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      destinationAt(position),
      _paint,
    );
  }

  /// Releases the baked texture.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    image.dispose();
  }
}

/// Image baking for [SpriteStack].
extension SpriteStackImageBake on SpriteStack {
  /// Rasterises one frame into a [ui.Image], ready for [BakedSpriteStackImage].
  ///
  /// Takes the same parameters as [SpriteStack.render], so a scene can bake the
  /// exact view it was drawing live. The call is `async` because
  /// `Picture.toImage` is asynchronous; bake in `onLoad` (or behind a loading
  /// screen) rather than during gameplay.
  ///
  /// ```dart
  /// final frame = await stack.bakeImage(yaw: 0.6, scale: 4, cut: roofCut);
  /// frame.draw(canvas, groundPosition);
  /// ```
  ///
  /// See also [SpriteStackImageTurntable] for a set of yaw angles.
  Future<BakedSpriteStackImage> bakeImage({
    double yaw = 0,
    double pitch = SpriteStack.defaultPitch,
    double roll = 0,
    double rollPivot = 0,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    bool outline = true,
    SpriteStackShadowMode shadow = SpriteStackShadowMode.cast,
    bool pixelSnap = true,
    ui.Color outlineColor = const ui.Color(0xFF181C24),
    ui.Color shadowColor = const ui.Color(0x55000000),
    ui.Offset shadowOffset = const ui.Offset(2, 3),
    int sliceStep = 1,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
  }) async {
    final frameIndex = frameCount == 1 ? 0 : frame.clamp(0, frameCount - 1);
    final bounds = boundsFor(
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      cut: cut,
      outline: outline,
      shadow: shadow,
      roll: roll,
      rollPivot: rollPivot,
      anchor: anchor,
      frame: frameIndex,
    );

    // `boundsFor` documents a possible 1 px overhang and leaves the shadow's
    // sideways offset out; three pixels of slack cover both.
    const bleed = 3.0;
    final width = (bounds.size.width + bleed * 2).ceil();
    final height = (bounds.size.height + bleed * 2).ceil();

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    // Put the drawn bounds' top-left at (bleed, bleed); the anchor point (the
    // `position` passed to `render`) lands at bleed + bounds.ground.
    canvas.translate(bleed + bounds.ground.dx, bleed + bounds.ground.dy);
    render(
      canvas,
      position: ui.Offset.zero,
      yaw: yaw,
      pitch: pitch,
      roll: roll,
      rollPivot: rollPivot,
      scale: scale,
      spacing: spacing,
      frame: frameIndex,
      motion: motion,
      time: time,
      cut: cut,
      outline: outline,
      shadow: shadow,
      pixelSnap: pixelSnap,
      outlineColor: outlineColor,
      shadowColor: shadowColor,
      shadowOffset: shadowOffset,
      sliceStep: sliceStep,
      anchor: anchor,
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    picture.dispose();

    return BakedSpriteStackImage._(
      image,
      bounds,
      yaw,
      frame: frameIndex,
      bleed: bleed,
    );
  }
}

/// A lazily baked turntable of [BakedSpriteStackImage], one per yaw bucket.
///
/// This is the texture counterpart of [SpriteStackTurntable]. Pixel art hides
/// the quantisation, so 48–72 buckets read as continuous rotation; each bucket
/// is one texture, which makes it the cheap path for a crowd of spinning props.
///
/// ```dart
/// final turntable = SpriteStackImageTurntable(tree, buckets: 72, scale: 4);
/// await turntable.warmUp(); // bake every bucket up front
/// // Per frame:
/// turntable.draw(canvas, groundPosition, yaw);
/// ```
///
/// Until a bucket is baked, [draw] falls back to `SpriteStack.render`, so the
/// prop is visible while the images finish.
class SpriteStackImageTurntable {
  SpriteStackImageTurntable(
    this.stack, {
    this.buckets = 72,
    this.pitch = SpriteStack.defaultPitch,
    this.roll = 0,
    this.rollPivot = 0,
    this.scale = 1,
    this.spacing = 1,
    this.outline = true,
    this.shadow = SpriteStackShadowMode.cast,
    this.outlineColor = const ui.Color(0xFF181C24),
    this.shadowColor = const ui.Color(0x55000000),
    this.shadowOffset = const ui.Offset(2, 3),
    this.pixelSnap = true,
  }) : assert(buckets > 0, 'buckets must be greater than 0');

  /// The stack every bucket is baked from.
  final SpriteStack stack;

  /// How many distinct yaw angles are baked.
  final int buckets;

  /// Camera tilt used for every bucket.
  final double pitch;

  /// Screen-space tilt baked into every bucket, in radians.
  final double roll;

  /// Pivot of [roll] as a fraction of the body height above the anchor.
  final double rollPivot;

  /// Uniform scale used for every bucket.
  final double scale;

  /// Lift between slices used for every bucket.
  final double spacing;

  /// Whether baked frames include the 1 px outline.
  final bool outline;

  /// What baked frames draw of the prop and its ground shadow.
  final SpriteStackShadowMode shadow;

  /// Outline ink colour.
  final ui.Color outlineColor;

  /// Ground shadow colour.
  final ui.Color shadowColor;

  /// Where the ground shadow is thrown, in art pixels; see
  /// `SpriteStack.render`.
  final ui.Offset shadowOffset;

  /// Whether baked frames snap the ground point to whole pixels.
  final bool pixelSnap;

  final Map<int, BakedSpriteStackImage> _frames = {};

  final Map<int, ui.Rect> _bounds = {};

  Future<void>? _warmUp;

  bool _disposed = false;

  /// Set when the platform cannot rasterise a `Picture` into an image.
  ///
  /// The turntable then stops baking and [draw] keeps rendering live: slower,
  /// but the prop still shows up.
  bool _imagesUnavailable = false;

  /// Yaw covered by a single bucket, in radians.
  double get yawStep => 2 * math.pi / buckets;

  /// Size of the stack's ground-slice footprint on screen.
  ///
  /// Only the ground slice: a tall prop reaches far above it, so culling has
  /// to use [paintBounds] instead.
  ui.Size get footprint => ui.Size(
        stack.sliceWidth * scale,
        stack.sliceHeight * SpriteStack.squashFor(pitch) * scale,
      );

  /// How many buckets have been baked so far.
  int get bakedFrameCount => _frames.length;

  /// Whether every bucket is baked and ready to draw.
  bool get isReady => _frames.length >= buckets;

  /// Bucket index closest to [yaw].
  int bucketFor(double yaw) {
    final turn = (yaw / (2 * math.pi)) % 1.0;
    return (turn * buckets).round() % buckets;
  }

  /// The baked image for [yaw], or `null` if that bucket is not ready yet.
  BakedSpriteStackImage? frameFor(double yaw) => _frames[bucketFor(yaw)];

  /// Everything the stack paints at [yaw], relative to the `position` passed
  /// to [draw].
  ///
  /// The footprint is only the ground slice, so a tree reaches well above it
  /// and a wide prop far to the sides. Culling against this rect — instead of
  /// the footprint — keeps a prop from popping out while its body is still on
  /// screen. The rect carries the same 3 px of slack the baked textures bake
  /// in, so it covers the outline and the shadow's sideways offset.
  ui.Rect paintBounds(double yaw) {
    final index = bucketFor(yaw);
    return _bounds.putIfAbsent(index, () {
      final bounds = stack.boundsFor(
        yaw: index * yawStep,
        pitch: pitch,
        roll: roll,
        rollPivot: rollPivot,
        scale: scale,
        spacing: spacing,
        outline: outline,
        shadow: shadow,
      );
      const pad = 3.0;
      return ui.Rect.fromLTWH(
        -bounds.ground.dx - pad,
        -bounds.ground.dy - pad,
        (bounds.size.width + pad * 2).ceilToDouble(),
        (bounds.size.height + pad * 2).ceilToDouble(),
      );
    });
  }

  /// Bakes every bucket, once, and shares the work between callers.
  ///
  /// Await this in `onLoad` so the first full turn does not hitch. Buckets
  /// already baked are reused, so calling it again is a no-op.
  Future<void> warmUp() {
    if (_disposed) return Future<void>.value();
    return _warmUp ??= _warmUpAll();
  }

  Future<void> _warmUpAll() async {
    for (var i = 0; i < buckets; i++) {
      if (_disposed || _imagesUnavailable) return;
      await _bakeBucket(i);
    }
  }

  /// Rasterises only the bucket [yaw] falls into.
  ///
  /// For props that never turn — a row of stands on a straight — this bakes
  /// one texture instead of the whole turntable.
  Future<void> bakeYaw(double yaw) async {
    if (_disposed) return;
    await _bakeBucket(bucketFor(yaw));
  }

  Future<void> _bakeBucket(int index) async {
    if (_disposed || _imagesUnavailable || _frames.containsKey(index)) return;
    try {
      final frame = await stack.bakeImage(
        yaw: index * yawStep,
        pitch: pitch,
        roll: roll,
        rollPivot: rollPivot,
        scale: scale,
        spacing: spacing,
        outline: outline,
        shadow: shadow,
        outlineColor: outlineColor,
        shadowColor: shadowColor,
        shadowOffset: shadowOffset,
        pixelSnap: pixelSnap,
      );
      if (_disposed) {
        frame.dispose();
        return;
      }
      _frames[index] = frame;
    } catch (_) {
      // No `Picture.toImage` on this platform: stop baking and let `draw` keep
      // rendering live.
      _imagesUnavailable = true;
    }
  }

  /// Draws the bucket closest to [yaw] with its anchor point at [position].
  ///
  /// Falls back to a live `Stack.render` while that bucket is still baking, so
  /// the prop never disappears; once [warmUp] finishes every draw is one
  /// texture.
  void draw(ui.Canvas canvas, ui.Offset position, double yaw) {
    assert(!_disposed, 'SpriteStackImageTurntable used after dispose()');
    final frame = frameFor(yaw);
    if (frame != null) {
      frame.draw(canvas, position);
      return;
    }
    stack.render(
      canvas,
      position: position,
      yaw: yaw,
      pitch: pitch,
      roll: roll,
      rollPivot: rollPivot,
      scale: scale,
      spacing: spacing,
      outline: outline,
      shadow: shadow,
      pixelSnap: pixelSnap,
      outlineColor: outlineColor,
      shadowColor: shadowColor,
      shadowOffset: shadowOffset,
    );
  }

  /// Disposes every baked frame.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final frame in _frames.values) {
      frame.dispose();
    }
    _frames.clear();
    _bounds.clear();
  }
}
